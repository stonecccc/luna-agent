import { useEffect, useMemo, useRef, useState } from "react";
import {
  ArrowDown,
  ArrowUp,
  FileText,
  Paperclip,
  RotateCcw,
  Square,
  X,
} from "lucide-react";
import { lunaApi, LunaApiError } from "../../api/client";
import type { AttachmentItem, BotSummary, ViewportTier } from "../../api/types";
import { useThreadsStore } from "../../stores/threadsStore";
import { useUiStore } from "../../stores/uiStore";
import { isImageAttachment, resolveAttachmentUrl } from "./AttachmentLightbox";
import { MarkdownContent } from "./MarkdownContent";
import { isPendingWidgetMessage, WidgetCard, WidgetPinnedBar } from "./WidgetCard";

export function ChatPane({
  bot,
  tier,
  bottomInset = 0,
}: {
  bot: BotSummary | null;
  tier: ViewportTier;
  bottomInset?: number;
}) {
  const activeThreadByBot = useThreadsStore((s) => s.activeThreadByBot);
  const buckets = useThreadsStore((s) => s.buckets);
  const widgetReceipts = useThreadsStore((s) => s.widgetReceipts);
  const loadMessages = useThreadsStore((s) => s.loadMessages);
  const loadOlderMessages = useThreadsStore((s) => s.loadOlderMessages);
  const sendMessage = useThreadsStore((s) => s.sendMessage);
  const submitWidgetAction = useThreadsStore((s) => s.submitWidgetAction);
  const interrupt = useThreadsStore((s) => s.interrupt);

  const enterToSend = useUiStore((s) => s.enterToSend);
  const setPreviewAttachment = useUiStore((s) => s.setPreviewAttachment);
  const highlightedWidgetId = useUiStore((s) => s.highlightedWidgetId);
  const highlightWidget = useUiStore((s) => s.highlightWidget);

  const threadId = bot
    ? activeThreadByBot[bot.id] || bot.mainThreadId || bot.threadId || ""
    : "";
  const bucket = threadId ? buckets[threadId] : undefined;

  const [draft, setDraft] = useState("");
  const [attachments, setAttachments] = useState<AttachmentItem[]>([]);
  const [uploading, setUploading] = useState(false);
  const [uploadError, setUploadError] = useState<string | null>(null);
  const [showScrollBtn, setShowScrollBtn] = useState(false);
  const [elapsedSec, setElapsedSec] = useState(0);

  const scrollRef = useRef<HTMLDivElement | null>(null);
  const stickyRef = useRef(true);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);

  useEffect(() => {
    if (threadId && !buckets[threadId]) {
      void loadMessages(threadId);
    }
  }, [threadId, buckets, loadMessages]);

  // Streaming elapsed timer (>0.4s shows natural language phase + timer)
  useEffect(() => {
    if (!bucket?.isStreaming || !bucket.streamStartedAt) {
      setElapsedSec(0);
      return;
    }
    const tick = () => {
      setElapsedSec(Math.max(0, Math.floor((Date.now() - (bucket.streamStartedAt || Date.now())) / 1000)));
    };
    tick();
    const id = window.setInterval(tick, 500);
    return () => window.clearInterval(id);
  }, [bucket?.isStreaming, bucket?.streamStartedAt]);

  // Smart sticky scroll: follow only when user is within 80px of bottom
  useEffect(() => {
    const el = scrollRef.current;
    if (!el || !stickyRef.current) return;
    el.scrollTop = el.scrollHeight;
  }, [bucket?.messages.length, bucket?.streamingText]);

  const handleScroll = () => {
    const el = scrollRef.current;
    if (!el) return;
    const distFromBottom = el.scrollHeight - el.scrollTop - el.clientHeight;
    const nearBottom = distFromBottom <= 80;
    stickyRef.current = nearBottom;
    setShowScrollBtn(!nearBottom);
  };

  const scrollToBottom = () => {
    const el = scrollRef.current;
    if (!el) return;
    stickyRef.current = true;
    setShowScrollBtn(false);
    el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
  };

  const pendingWidgets = useMemo(
    () => (bucket?.messages || []).filter((m) => isPendingWidgetMessage(m, widgetReceipts)),
    [bucket?.messages, widgetReceipts],
  );

  const jumpToWidget = (messageId: string) => {
    highlightWidget(messageId);
    const el = document.getElementById(`widget-anchor-${messageId}`);
    el?.scrollIntoView({ behavior: "smooth", block: "center" });
    window.setTimeout(() => highlightWidget(null), 2200);
  };

  const handleFiles = async (fileList: FileList | File[]) => {
    const files = Array.from(fileList);
    if (files.length === 0) return;
    setUploading(true);
    setUploadError(null);
    try {
      const uploaded: AttachmentItem[] = [];
      for (const file of files) {
        const item = await lunaApi.uploadAttachment(file);
        uploaded.push(item);
      }
      setAttachments((prev) => [...prev, ...uploaded]);
    } catch (err) {
      setUploadError(err instanceof LunaApiError ? err.message : "附件上传没成功，请重试。");
    } finally {
      setUploading(false);
    }
  };

  const handleSend = async () => {
    if (!bot || !threadId) return;
    if (!draft.trim() && attachments.length === 0) return;
    const textToSend = draft;
    const filesToSend = attachments;
    setDraft("");
    setAttachments([]);
    if (textareaRef.current) {
      textareaRef.current.style.height = "auto";
    }
    stickyRef.current = true;
    await sendMessage(bot.id, threadId, textToSend, filesToSend);
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Enter" && !e.nativeEvent.isComposing) {
      if (enterToSend && !e.shiftKey) {
        e.preventDefault();
        void handleSend();
      } else if (!enterToSend && (e.metaKey || e.ctrlKey)) {
        e.preventDefault();
        void handleSend();
      }
    }
  };

  const handlePaste = (e: React.ClipboardEvent<HTMLTextAreaElement>) => {
    const items = e.clipboardData?.files;
    if (items && items.length > 0) {
      e.preventDefault();
      void handleFiles(items);
    }
  };

  if (!bot) {
    return (
      <div className="flex flex-1 items-center justify-center p-6 text-center">
        <div className="space-y-2">
          <div className="text-[16px] font-medium" style={{ color: "var(--luna-text-primary)" }}>
            还没有选中助手
          </div>
          <div className="text-[14px]" style={{ color: "var(--luna-text-secondary)" }}>
            从左侧选择一位助手即可开始对话
          </div>
        </div>
      </div>
    );
  }

  const isStreaming = Boolean(bucket?.isStreaming || bot.busy);
  const messages = bucket?.messages || [];

  return (
    <div
      className="relative flex min-h-0 flex-1 flex-col"
      onDragOver={(e) => e.preventDefault()}
      onDrop={(e) => {
        e.preventDefault();
        if (e.dataTransfer?.files?.length) {
          void handleFiles(e.dataTransfer.files);
        }
      }}
    >
      {/* 36px 顶部进行中任务条 */}
      {isStreaming && (
        <div
          className="relative flex h-9 shrink-0 items-center justify-between px-4 text-[13px]"
          style={{
            background: "var(--luna-surface-primary)",
            borderBottom: "0.5px solid var(--luna-hairline)",
          }}
        >
          <div className="flex items-center gap-2 truncate">
            <span
              className="h-2 w-2 shrink-0 animate-pulse rounded-full"
              style={{ background: "var(--luna-status-busy)" }}
            />
            <span className="truncate" style={{ color: "var(--luna-text-primary)" }}>
              {bucket?.phaseLabel || "正在处理你的请求…"}
            </span>
            {elapsedSec > 0 && (
              <span style={{ color: "var(--luna-text-tertiary)" }}>{elapsedSec} 秒</span>
            )}
          </div>
          <button
            type="button"
            onClick={() => void interrupt(bot.id, threadId)}
            className="luna-pressable flex h-7 items-center gap-1 rounded-full px-2.5 text-[12px] font-medium"
            style={{
              background: "var(--luna-surface-elevated)",
              color: "var(--luna-text-primary)",
            }}
          >
            <Square className="h-3 w-3 fill-current" />
            <span>停止</span>
          </button>
          <div
            className="absolute bottom-0 left-0 h-[2px] w-1/3 animate-pulse"
            style={{ background: "var(--luna-accent)" }}
          />
        </div>
      )}

      {/* 顶部待确认交互卡片定位条 */}
      <WidgetPinnedBar pendingWidgets={pendingWidgets} onJump={jumpToWidget} />

      {/* 消息滚动主区 */}
      <div
        ref={scrollRef}
        onScroll={handleScroll}
        className="flex-1 overflow-y-auto px-4 py-5 sm:px-6"
      >
        <div className="luna-readable space-y-5">
          {bucket?.hasMore && (
            <div className="flex justify-center">
              <button
                type="button"
                disabled={bucket.loadingMore}
                onClick={() => void loadOlderMessages(threadId)}
                className="luna-pressable min-h-[36px] rounded-full px-4 text-[13px]"
                style={{
                  background: "var(--luna-surface-primary)",
                  color: "var(--luna-text-secondary)",
                  border: "0.5px solid var(--luna-hairline)",
                }}
              >
                {bucket.loadingMore ? "正在加载更早的消息…" : "查看更早的消息"}
              </button>
            </div>
          )}

          {bucket?.loading && messages.length === 0 && (
            <div className="py-12 text-center text-[14px]" style={{ color: "var(--luna-text-secondary)" }}>
              正在读取对话记录…
            </div>
          )}

          {bucket?.error && (
            <div
              className="flex items-center justify-between gap-3 rounded-[16px] px-4 py-3 text-[13px]"
              style={{
                background: "color-mix(in srgb, var(--luna-status-error) 12%, transparent)",
                color: "var(--luna-status-error)",
              }}
            >
              <span>{bucket.error}</span>
              <button
                type="button"
                onClick={() => void loadMessages(threadId)}
                className="luna-pressable flex min-h-[36px] shrink-0 items-center gap-1 rounded-[10px] px-3 font-medium"
                style={{
                  background: "var(--luna-surface-elevated)",
                  color: "var(--luna-text-primary)",
                }}
              >
                <RotateCcw className="h-3.5 w-3.5" />
                <span>重试</span>
              </button>
            </div>
          )}

          {!bucket?.loading && messages.length === 0 && !bucket?.streamingText && (
            <div className="py-16 text-center">
              <div className="text-[18px] font-semibold" style={{ color: "var(--luna-text-primary)" }}>
                {bot.name}
              </div>
              <p className="mt-1.5 text-[14px]" style={{ color: "var(--luna-text-secondary)" }}>
                {bot.role || "直接说出你想办的事，我来帮你搞定"}
              </p>
            </div>
          )}

          {messages.map((msg) => {
            const isUser = msg.role === "user";
            const msgAttachments = [...(msg.attachments || []), ...(msg.files || [])];
            const text = (msg.text || "").trim();

            if (!text && msgAttachments.length === 0 && !msg.widget) {
              return null;
            }

            if (isUser) {
              return (
                <div key={msg.id} className="flex flex-col items-end gap-1.5">
                  <div
                    className="max-w-[82%] rounded-[18px] px-4 py-2.5 text-[15px] leading-relaxed"
                    style={{
                      background: "var(--luna-surface-secondary)",
                      color: "var(--luna-text-primary)",
                      opacity: msg.pending ? 0.7 : 1,
                    }}
                  >
                    {text && <div className="whitespace-pre-wrap break-words">{text}</div>}
                    {msgAttachments.length > 0 && (
                      <div className="mt-2 flex flex-wrap gap-2">
                        {msgAttachments.map((att, idx) => {
                          const isImg = isImageAttachment(att);
                          const thumb = resolveAttachmentUrl(att, true);
                          return (
                            <button
                              key={`${att.key || att.name || idx}`}
                              type="button"
                              onClick={() => setPreviewAttachment(att)}
                              className="luna-pressable overflow-hidden rounded-[12px] text-left"
                              style={{
                                background: "var(--luna-surface-primary)",
                                border: "0.5px solid var(--luna-hairline)",
                              }}
                            >
                              {isImg && thumb ? (
                                <img
                                  src={thumb}
                                  alt={att.name || "图片"}
                                  className="h-28 w-28 object-cover"
                                  loading="lazy"
                                />
                              ) : (
                                <div className="flex items-center gap-1.5 px-3 py-2 text-[12px]">
                                  <FileText className="h-4 w-4 shrink-0" style={{ color: "var(--luna-accent)" }} />
                                  <span className="max-w-[160px] truncate">{att.name || att.filename || "附件"}</span>
                                </div>
                              )}
                            </button>
                          );
                        })}
                      </div>
                    )}
                  </div>
                  {msg.failed && (
                    <button
                      type="button"
                      onClick={() => void sendMessage(bot.id, threadId, text, msgAttachments)}
                      className="text-[12px]"
                      style={{ color: "var(--luna-status-error)" }}
                    >
                      没发出去，点这里重发
                    </button>
                  )}
                </div>
              );
            }

            // AI 回复：无重气泡，全宽编辑式正文 + 左侧 2px 细蓝竖线
            return (
              <div
                key={msg.id}
                className="pl-3.5"
                style={{ borderLeft: "2px solid var(--luna-accent)" }}
              >
                {text && <MarkdownContent content={text} />}

                {msgAttachments.length > 0 && (
                  <div className="mt-2.5 flex flex-wrap gap-2.5">
                    {msgAttachments.map((att, idx) => {
                      const isImg = isImageAttachment(att);
                      const thumb = resolveAttachmentUrl(att, true);
                      return (
                        <button
                          key={`${att.key || att.name || idx}`}
                          type="button"
                          onClick={() => setPreviewAttachment(att)}
                          className="luna-pressable overflow-hidden rounded-[14px] text-left"
                          style={{
                            background: "var(--luna-surface-primary)",
                            border: "0.5px solid var(--luna-border)",
                          }}
                        >
                          {isImg && thumb ? (
                            <img
                              src={thumb}
                              alt={att.name || "图片"}
                              className="h-36 max-w-[240px] object-cover"
                              loading="lazy"
                            />
                          ) : (
                            <div className="flex items-center gap-2 px-3.5 py-2.5 text-[13px]">
                              <FileText className="h-4 w-4 shrink-0" style={{ color: "var(--luna-accent)" }} />
                              <span className="max-w-[200px] truncate">{att.name || att.filename || "查看文件"}</span>
                            </div>
                          )}
                        </button>
                      );
                    })}
                  </div>
                )}

                {msg.widget && (
                  <WidgetCard
                    message={msg}
                    receipt={widgetReceipts[msg.id]}
                    highlighted={highlightedWidgetId === msg.id}
                    onSelect={async (label, payloadText) => {
                      await submitWidgetAction(bot.id, threadId, msg.id, label, payloadText);
                    }}
                  />
                )}
              </div>
            );
          })}

          {/* 实时流式吐字（rAF 合帧） */}
          {bucket?.streamingText && (
            <div
              className="pl-3.5"
              style={{ borderLeft: "2px solid var(--luna-accent)" }}
            >
              <MarkdownContent content={bucket.streamingText} />
            </div>
          )}
        </div>
      </div>

      {/* 回到底部悬浮胶囊 */}
      {showScrollBtn && (
        <button
          type="button"
          onClick={scrollToBottom}
          className="luna-glass luna-pressable absolute bottom-24 right-5 flex min-h-[36px] items-center gap-1.5 rounded-full px-3.5 text-[13px] font-medium shadow-sm"
          style={{
            color: "var(--luna-text-primary)",
            border: "0.5px solid var(--luna-border)",
          }}
        >
          <ArrowDown className="h-4 w-4" />
          <span>回到底部</span>
        </button>
      )}

      {/* 底部输入栏 */}
      <div
        className="shrink-0 px-3 pt-2 sm:px-6"
        style={{
          paddingBottom: tier === "ios" ? `calc(10px + ${bottomInset}px)` : "14px",
        }}
      >
        <div className="luna-readable">
          {uploadError && (
            <div
              className="mb-2 flex items-center justify-between rounded-[12px] px-3 py-1.5 text-[12px]"
              style={{
                background: "color-mix(in srgb, var(--luna-status-error) 12%, transparent)",
                color: "var(--luna-status-error)",
              }}
            >
              <span>{uploadError}</span>
              <button type="button" onClick={() => setUploadError(null)}>
                <X className="h-3.5 w-3.5" />
              </button>
            </div>
          )}

          {attachments.length > 0 && (
            <div className="mb-2 flex flex-wrap gap-2">
              {attachments.map((att, idx) => (
                <div
                  key={`${att.key || att.name || idx}`}
                  className="flex items-center gap-1.5 rounded-full px-3 py-1 text-[12px]"
                  style={{
                    background: "var(--luna-surface-primary)",
                    border: "0.5px solid var(--luna-border)",
                  }}
                >
                  <span className="max-w-[140px] truncate">{att.name || "附件"}</span>
                  <button
                    type="button"
                    onClick={() => setAttachments((prev) => prev.filter((_, i) => i !== idx))}
                    aria-label="移除附件"
                  >
                    <X className="h-3.5 w-3.5" />
                  </button>
                </div>
              ))}
            </div>
          )}

          <div
            className="luna-glass flex items-end gap-2 rounded-[24px] px-2.5 py-2"
            style={{ border: "0.5px solid var(--luna-border)" }}
          >
            <input
              ref={fileInputRef}
              type="file"
              multiple
              className="hidden"
              onChange={(e) => {
                if (e.target.files?.length) {
                  void handleFiles(e.target.files);
                  e.target.value = "";
                }
              }}
            />
            <button
              type="button"
              disabled={uploading}
              onClick={() => fileInputRef.current?.click()}
              aria-label="添加图片或文件"
              className="luna-pressable flex h-10 w-10 shrink-0 items-center justify-center rounded-full"
              style={{ color: "var(--luna-text-secondary)" }}
            >
              <Paperclip className="h-5 w-5" />
            </button>

            <textarea
              ref={textareaRef}
              rows={1}
              value={draft}
              onChange={(e) => {
                setDraft(e.target.value);
                e.target.style.height = "auto";
                e.target.style.height = `${Math.min(e.target.scrollHeight, 150)}px`;
              }}
              onKeyDown={handleKeyDown}
              onPaste={handlePaste}
              placeholder={uploading ? "正在上传附件…" : `发消息给 ${bot.name}…`}
              className="max-h-[150px] min-h-[38px] flex-1 resize-none bg-transparent py-2 text-[15px] leading-snug outline-none"
              style={{ color: "var(--luna-text-primary)" }}
            />

            {isStreaming ? (
              <button
                type="button"
                onClick={() => void interrupt(bot.id, threadId)}
                aria-label="停止回复"
                className="luna-pressable flex h-10 w-10 shrink-0 items-center justify-center rounded-full text-white"
                style={{ background: "var(--luna-status-error)" }}
              >
                <Square className="h-4 w-4 fill-current" />
              </button>
            ) : (
              <button
                type="button"
                disabled={!draft.trim() && attachments.length === 0}
                onClick={() => void handleSend()}
                aria-label="发送消息"
                className="luna-pressable flex h-10 w-10 shrink-0 items-center justify-center rounded-full text-white disabled:opacity-35"
                style={{ background: "var(--luna-accent)" }}
              >
                <ArrowUp className="h-5 w-5" />
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
