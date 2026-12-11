import type {
  AttachmentItem,
  AuthStatusResponse,
  BoardSnapshot,
  BotsPayload,
  ThreadMessagesResponse,
  ThreadSummary,
  WorkbenchSnapshot,
} from "./types";

export class LunaApiError extends Error {
  status: number;
  isAuthError: boolean;
  recoverable: boolean;

  constructor(message: string, status: number, opts?: { isAuthError?: boolean; recoverable?: boolean }) {
    super(message);
    this.name = "LunaApiError";
    this.status = status;
    this.isAuthError = Boolean(opts?.isAuthError);
    this.recoverable = opts?.recoverable ?? true;
  }
}

export function mapFriendlyError(status: number, fallbackMessage?: string): string {
  if (status === 0) return "暂时没连上主控电脑，请检查网络后点重试。";
  if (status === 401 || status === 403) return "登录已失效，请重新连接主控电脑。";
  if (status === 404) return "没找到对应的内容，请刷新后再试。";
  if (status === 413) return "发送的内容或附件太大了，换个小一点的文件试试。";
  if (status === 429) return "操作太快了，请稍等几秒再试。";
  if (status >= 500) return "主控电脑正在忙或暂未响应，请稍后重试。";
  return fallbackMessage || "操作没有完成，请点这里重试。";
}

type AuthFailureListener = () => void;
let onAuthFailure: AuthFailureListener | null = null;

export function registerAuthFailureListener(fn: AuthFailureListener | null): void {
  onAuthFailure = fn;
}

async function requestJson<T>(
  path: string,
  init: RequestInit = {},
  { skipAuthCallback = false } = {},
): Promise<T> {
  let resp: Response;
  try {
    resp = await fetch(path, {
      credentials: "same-origin",
      ...init,
      headers: {
        Accept: "application/json",
        ...(init.body && !(init.body instanceof FormData)
          ? { "Content-Type": "application/json; charset=utf-8" }
          : {}),
        ...(init.headers || {}),
      },
    });
  } catch {
    throw new LunaApiError(mapFriendlyError(0), 0, { recoverable: true });
  }

  if (resp.status === 401 || resp.status === 403) {
    // 严格遵守安全红线：鉴权失败立即清理敏感视图，绝不降级展示缓存
    if (!skipAuthCallback) onAuthFailure?.();
    let serverMsg = "";
    try {
      const errBody = (await resp.json()) as { error?: string };
      if (typeof errBody?.error === "string" && !/[A-Za-z0-9_]{3,}\s*[:=]|\b(401|403|token|api)\b/i.test(errBody.error)) {
        serverMsg = errBody.error;
      }
    } catch (err) {
      console.debug("[luna-web] non-JSON auth error response", err);
    }
    throw new LunaApiError(serverMsg || mapFriendlyError(resp.status), resp.status, {
      isAuthError: true,
      recoverable: true,
    });
  }

  if (!resp.ok) {
    let serverMsg = "";
    try {
      const errBody = (await resp.json()) as { error?: string; message?: string };
      const raw = errBody?.error || errBody?.message || "";
      if (raw && !/\b(error|exception|stack|json|http|50[0-9]|40[0-9]|api|token)\b/i.test(raw)) {
        serverMsg = raw;
      }
    } catch (err) {
      console.debug("[luna-web] non-JSON error response", err);
    }
    throw new LunaApiError(serverMsg || mapFriendlyError(resp.status), resp.status);
  }

  const ct = resp.headers.get("content-type") || "";
  if (ct.includes("application/json")) {
    return (await resp.json()) as T;
  }
  return {} as T;
}

export const lunaApi = {
  getAuthStatus(): Promise<AuthStatusResponse> {
    return requestJson<AuthStatusResponse>("/auth/status", { method: "GET" }, { skipAuthCallback: true });
  },

  pairWithCode(code: string): Promise<{ ok: boolean; authenticated: boolean }> {
    return requestJson("/auth/web-pair", {
      method: "POST",
      body: JSON.stringify({ code }),
    }, { skipAuthCallback: true });
  },

  pairWithAppToken(appToken: string): Promise<{ ok: boolean; authenticated: boolean }> {
    return requestJson("/auth/web-pair", {
      method: "POST",
      body: JSON.stringify({ appToken }),
    }, { skipAuthCallback: true });
  },

  logout(): Promise<{ ok: boolean; authenticated: boolean }> {
    return requestJson("/auth/logout", { method: "POST" }, { skipAuthCallback: true });
  },

  getBots(): Promise<BotsPayload> {
    return requestJson<BotsPayload>("/api/bots?messages=0&compact=1", { method: "GET" });
  },

  getThreadMessages(
    threadId: string,
    opts?: { limit?: number; beforeId?: string },
  ): Promise<ThreadMessagesResponse> {
    const params = new URLSearchParams({
      compact: "1",
      limit: String(opts?.limit ?? 40),
    });
    if (opts?.beforeId) params.set("beforeId", opts.beforeId);
    return requestJson<ThreadMessagesResponse>(
      `/api/threads/${encodeURIComponent(threadId)}/messages?${params.toString()}`,
      { method: "GET" },
    );
  },

  async getBotThreads(botId: string): Promise<ThreadSummary[]> {
    try {
      const res = await requestJson<{ threads?: ThreadSummary[] } | ThreadSummary[]>(
        `/api/bots/${encodeURIComponent(botId)}/threads`,
        { method: "GET" },
      );
      return Array.isArray(res) ? res : res.threads || [];
    } catch {
      return [];
    }
  },

  sendMessage(
    botId: string,
    payload: {
      text: string;
      threadId?: string;
      attachments?: AttachmentItem[];
      widgetAction?: Record<string, unknown>;
    },
  ): Promise<{ ok?: boolean; threadId?: string; messageId?: string }> {
    return requestJson(`/api/bots/${encodeURIComponent(botId)}/messages`, {
      method: "POST",
      body: JSON.stringify(payload),
    });
  },

  interruptBot(botId: string, threadId?: string): Promise<{ ok?: boolean }> {
    return requestJson(`/api/bots/${encodeURIComponent(botId)}/interrupt`, {
      method: "POST",
      body: JSON.stringify(threadId ? { threadId } : {}),
    });
  },

  startFreshThread(botId: string): Promise<{ threadId?: string; id?: string }> {
    return requestJson(`/api/bots/${encodeURIComponent(botId)}/start-fresh`, {
      method: "POST",
      body: JSON.stringify({}),
    });
  },

  async uploadAttachment(file: File): Promise<AttachmentItem> {
    const uploadId = `web_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
    const form = new FormData();
    form.append("file", file, file.name);
    const res = await requestJson<Record<string, unknown>>(
      `/api/attachments?uploadId=${encodeURIComponent(uploadId)}`,
      {
        method: "POST",
        body: form,
      },
    );
    const item = (res.attachment as AttachmentItem | undefined) || (res as unknown as AttachmentItem);
    const key = item.key || item.id || "";
    const url = item.url || (key ? `/api/attachments/${encodeURIComponent(key)}` : "");
    return {
      ...item,
      name: item.name || item.filename || file.name,
      mimeType: item.mimeType || item.contentType || file.type,
      size: item.size ?? file.size,
      url,
    };
  },

  getBoard(): Promise<BoardSnapshot> {
    return requestJson<BoardSnapshot>("/api/board?compact=1", { method: "GET" });
  },

  getWorkbench(): Promise<WorkbenchSnapshot> {
    return requestJson<WorkbenchSnapshot>("/api/workbench/snapshot", { method: "GET" });
  },
};
