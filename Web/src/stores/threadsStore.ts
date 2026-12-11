import { create } from "zustand";
import { lunaApi, LunaApiError } from "../api/client";
import type { SseConnectionState, SseEventEnvelope } from "../api/sse";
import type { AttachmentItem, ChatMessage, ThreadSummary } from "../api/types";

interface ThreadBucket {
  messages: ChatMessage[];
  hasMore: boolean;
  loading: boolean;
  loadingMore: boolean;
  error: string | null;
  streamingText: string;
  streamingThinking: string;
  isStreaming: boolean;
  streamStartedAt: number | null;
  phaseLabel: string;
}

interface ThreadsState {
  activeThreadByBot: Record<string, string>;
  threadsByBot: Record<string, ThreadSummary[]>;
  buckets: Record<string, ThreadBucket>;
  widgetReceipts: Record<string, string>;
  connectionState: SseConnectionState;

  setConnectionState: (state: SseConnectionState) => void;
  setActiveThread: (botId: string, threadId: string) => void;
  loadBotThreads: (botId: string) => Promise<void>;
  loadMessages: (threadId: string, opts?: { silent?: boolean }) => Promise<void>;
  loadOlderMessages: (threadId: string) => Promise<void>;
  sendMessage: (
    botId: string,
    threadId: string,
    text: string,
    attachments?: AttachmentItem[],
  ) => Promise<boolean>;
  submitWidgetAction: (
    botId: string,
    threadId: string,
    messageId: string,
    label: string,
    payloadText: string,
  ) => Promise<boolean>;
  interrupt: (botId: string, threadId?: string) => Promise<void>;
  startFresh: (botId: string) => Promise<string | null>;
  applySseEvent: (env: SseEventEnvelope) => void;
  reset: () => void;
}

const emptyBucket = (): ThreadBucket => ({
  messages: [],
  hasMore: false,
  loading: false,
  loadingMore: false,
  error: null,
  streamingText: "",
  streamingThinking: "",
  isStreaming: false,
  streamStartedAt: null,
  phaseLabel: "",
});

// rAF-batched delta buffer to guarantee zero-jitter streaming (≤1 React update per animation frame)
const pendingDeltas = new Map<string, { text: string; thinking: string; phase?: string }>();
let rafHandle: number | null = null;

function mergeUniqueMessages(existing: ChatMessage[], incoming: ChatMessage[], prepend = false): ChatMessage[] {
  const byId = new Map<string, ChatMessage>();
  const ordered = prepend ? [...incoming, ...existing] : [...existing, ...incoming];
  for (const m of ordered) {
    if (!m?.id) continue;
    const prev = byId.get(m.id);
    byId.set(m.id, prev ? { ...prev, ...m } : m);
  }
  return Array.from(byId.values()).sort((a, b) => (a.at ?? 0) - (b.at ?? 0));
}

export const useThreadsStore = create<ThreadsState>((set, get) => {
  const flushDeltas = () => {
    rafHandle = null;
    if (pendingDeltas.size === 0) return;
    const snapshot = new Map(pendingDeltas);
    pendingDeltas.clear();
    set((state) => {
      const nextBuckets = { ...state.buckets };
      for (const [tid, buf] of snapshot.entries()) {
        const cur = nextBuckets[tid] ?? emptyBucket();
        nextBuckets[tid] = {
          ...cur,
          isStreaming: true,
          streamStartedAt: cur.streamStartedAt ?? Date.now(),
          streamingText: cur.streamingText + buf.text,
          streamingThinking: buf.thinking ? cur.streamingThinking + buf.thinking : cur.streamingThinking,
          phaseLabel: buf.phase || (cur.streamingText || buf.text ? "正在回复…" : "正在思考…"),
        };
      }
      return { buckets: nextBuckets };
    });
  };

  const enqueueDelta = (threadId: string, textDelta: string, thinkingDelta = "", phase?: string) => {
    const cur = pendingDeltas.get(threadId) ?? { text: "", thinking: "" };
    cur.text += textDelta;
    cur.thinking += thinkingDelta;
    if (phase) cur.phase = phase;
    pendingDeltas.set(threadId, cur);
    if (rafHandle === null) {
      rafHandle = window.requestAnimationFrame(flushDeltas);
    }
  };

  return {
    activeThreadByBot: {},
    threadsByBot: {},
    buckets: {},
    widgetReceipts: {},
    connectionState: "connecting",

    setConnectionState(connectionState) {
      set({ connectionState });
    },

    setActiveThread(botId, threadId) {
      set((state) => ({
        activeThreadByBot: { ...state.activeThreadByBot, [botId]: threadId },
      }));
    },

    async loadBotThreads(botId) {
      const threads = await lunaApi.getBotThreads(botId);
      set((state) => ({
        threadsByBot: { ...state.threadsByBot, [botId]: threads },
      }));
    },

    async loadMessages(threadId, opts) {
      if (!threadId) return;
      const cur = get().buckets[threadId] ?? emptyBucket();
      if (!opts?.silent) {
        set((state) => ({
          buckets: {
            ...state.buckets,
            [threadId]: { ...cur, loading: true, error: null },
          },
        }));
      }
      try {
        const res = await lunaApi.getThreadMessages(threadId, { limit: 40 });
        const incoming = Array.isArray(res.messages) ? res.messages : [];
        set((state) => {
          const latest = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: {
                ...latest,
                messages: incoming,
                hasMore: Boolean(res.hasMore),
                loading: false,
                error: null,
              },
            },
          };
        });
      } catch (err) {
        if (err instanceof LunaApiError && err.isAuthError) {
          get().reset();
          return;
        }
        const msg = err instanceof LunaApiError ? err.message : "没能加载聊天记录，点这里重试。";
        set((state) => {
          const latest = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: { ...latest, loading: false, error: msg },
            },
          };
        });
      }
    },

    async loadOlderMessages(threadId) {
      const cur = get().buckets[threadId];
      if (!cur || !cur.hasMore || cur.loadingMore || cur.messages.length === 0) return;
      const oldestId = cur.messages[0]?.id;
      if (!oldestId) return;
      set((state) => ({
        buckets: {
          ...state.buckets,
          [threadId]: { ...cur, loadingMore: true },
        },
      }));
      try {
        const res = await lunaApi.getThreadMessages(threadId, { limit: 40, beforeId: oldestId });
        const older = Array.isArray(res.messages) ? res.messages : [];
        set((state) => {
          const latest = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: {
                ...latest,
                messages: mergeUniqueMessages(latest.messages, older, true),
                hasMore: Boolean(res.hasMore),
                loadingMore: false,
              },
            },
          };
        });
      } catch {
        set((state) => {
          const latest = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: { ...latest, loadingMore: false },
            },
          };
        });
      }
    },

    async sendMessage(botId, threadId, text, attachments = []) {
      const trimmed = text.trim();
      if (!trimmed && attachments.length === 0) return false;
      const tempId = `local_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
      const optimistic: ChatMessage = {
        id: tempId,
        at: Date.now(),
        role: "user",
        kind: "text",
        text: trimmed,
        attachments: attachments.length ? attachments : undefined,
        pending: true,
      };
      set((state) => {
        const cur = state.buckets[threadId] ?? emptyBucket();
        return {
          buckets: {
            ...state.buckets,
            [threadId]: {
              ...cur,
              messages: [...cur.messages, optimistic],
              isStreaming: true,
              streamStartedAt: Date.now(),
              phaseLabel: "正在理解你的要求…",
              error: null,
            },
          },
        };
      });

      try {
        const res = await lunaApi.sendMessage(botId, {
          text: trimmed,
          threadId,
          ...(attachments.length ? { attachments } : {}),
        });
        set((state) => {
          const cur = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: {
                ...cur,
                messages: cur.messages.map((m) =>
                  m.id === tempId
                    ? { ...m, id: res.messageId || m.id, pending: false }
                    : m,
                ),
              },
            },
          };
        });
        return true;
      } catch (err) {
        const msg = err instanceof LunaApiError ? err.message : "消息没发出去，点这里重试。";
        set((state) => {
          const cur = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: {
                ...cur,
                messages: cur.messages.map((m) =>
                  m.id === tempId ? { ...m, pending: false, failed: true } : m,
                ),
                isStreaming: false,
                streamStartedAt: null,
                phaseLabel: "",
                error: msg,
              },
            },
          };
        });
        return false;
      }
    },

    async submitWidgetAction(botId, threadId, messageId, label, payloadText) {
      set((state) => ({
        widgetReceipts: { ...state.widgetReceipts, [messageId]: label },
      }));
      const ok = await get().sendMessage(botId, threadId, payloadText);
      if (!ok) {
        set((state) => {
          const next = { ...state.widgetReceipts };
          delete next[messageId];
          return { widgetReceipts: next };
        });
      }
      return ok;
    },

    async interrupt(botId, threadId) {
      try {
        await lunaApi.interruptBot(botId, threadId);
      } catch (err) {
        console.warn("[luna-web] interruptBot failed, resetting local stream state", err);
      }
      if (threadId) {
        set((state) => {
          const cur = state.buckets[threadId] ?? emptyBucket();
          return {
            buckets: {
              ...state.buckets,
              [threadId]: {
                ...cur,
                isStreaming: false,
                streamStartedAt: null,
                phaseLabel: "",
              },
            },
          };
        });
      }
    },

    async startFresh(botId) {
      try {
        const res = await lunaApi.startFreshThread(botId);
        const newTid = res.threadId || res.id || null;
        if (newTid) {
          set((state) => ({
            activeThreadByBot: { ...state.activeThreadByBot, [botId]: newTid },
            buckets: { ...state.buckets, [newTid]: emptyBucket() },
          }));
        }
        return newTid;
      } catch {
        return null;
      }
    },

    applySseEvent(env) {
      const tid = String(env.threadId || env.event?.threadId || "");
      if (!tid) return;

      // 1. Runtime streaming events
      if (env.kind === "runtime" && env.event) {
        const ev = env.event;
        if (ev.type === "turn.started") {
          set((state) => {
            const cur = state.buckets[tid] ?? emptyBucket();
            return {
              buckets: {
                ...state.buckets,
                [tid]: {
                  ...cur,
                  isStreaming: true,
                  streamStartedAt: Date.now(),
                  streamingText: "",
                  streamingThinking: "",
                  phaseLabel: "正在思考…",
                },
              },
            };
          });
          return;
        }
        if (ev.type === "content.delta") {
          if (ev.streamKind === "reasoning_text") {
            enqueueDelta(tid, "", ev.delta || "", "正在整理思路…");
          } else if (typeof ev.delta === "string" && ev.delta) {
            enqueueDelta(tid, ev.delta, "", "正在回复…");
          }
          return;
        }
        if (ev.type === "item.completed" && ev.itemType === "assistant_text" && typeof ev.text === "string") {
          pendingDeltas.delete(tid);
          set((state) => {
            const cur = state.buckets[tid] ?? emptyBucket();
            return {
              buckets: {
                ...state.buckets,
                [tid]: {
                  ...cur,
                  streamingText: ev.text || cur.streamingText,
                },
              },
            };
          });
          return;
        }
        if (ev.type === "turn.completed" || ev.type === "runtime.error") {
          pendingDeltas.delete(tid);
          set((state) => {
            const cur = state.buckets[tid] ?? emptyBucket();
            return {
              buckets: {
                ...state.buckets,
                [tid]: {
                  ...cur,
                  isStreaming: false,
                  streamStartedAt: null,
                  streamingText: "",
                  streamingThinking: "",
                  phaseLabel: "",
                },
              },
            };
          });
          void get().loadMessages(tid, { silent: true });
          return;
        }
      }

      // 2. Message add / patch events
      if ((env.kind === "message" || env.kind === "message.add" || env.kind === "message.patch") && env.message) {
        const incomingMsg = env.message as unknown as ChatMessage;
        if (!incomingMsg.id) return;
        set((state) => {
          const cur = state.buckets[tid] ?? emptyBucket();
          const isBotReply = incomingMsg.role === "bot" || incomingMsg.role === "assistant";
          // Replace optimistic local message if same user text arrives
          const filtered =
            incomingMsg.role === "user"
              ? cur.messages.filter(
                  (m) => !(m.id.startsWith("local_") && m.text === incomingMsg.text),
                )
              : cur.messages;
          return {
            buckets: {
              ...state.buckets,
              [tid]: {
                ...cur,
                messages: mergeUniqueMessages(filtered, [incomingMsg]),
                ...(isBotReply && incomingMsg.text
                  ? { streamingText: "", isStreaming: false, streamStartedAt: null, phaseLabel: "" }
                  : {}),
              },
            },
          };
        });
      }
    },

    reset() {
      pendingDeltas.clear();
      set({
        activeThreadByBot: {},
        threadsByBot: {},
        buckets: {},
        widgetReceipts: {},
      });
    },
  };
});
