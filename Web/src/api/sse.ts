import { LunaApiError, lunaApi } from "./client.ts";

export type SseConnectionState = "connecting" | "connected" | "reconnecting" | "offline";

export interface SseEventEnvelope {
  kind?: string;
  type?: string;
  botId?: string;
  threadId?: string;
  messageId?: string;
  message?: Record<string, unknown>;
  patch?: Record<string, unknown>;
  event?: {
    type?: string;
    streamKind?: string;
    delta?: string;
    text?: string;
    itemType?: string;
    status?: string;
    reason?: string;
    threadId?: string;
    botId?: string;
  };
  [key: string]: unknown;
}

export interface SseClientOptions {
  onEvent: (envelope: SseEventEnvelope) => void;
  onStateChange: (state: SseConnectionState) => void;
  onReconnectSync?: () => void;
  onAuthExpired?: () => void;
  checkAuthStatus?: () => Promise<{ authenticated: boolean }>;
  createEventSource?: (url: string, init: EventSourceInit) => EventSource;
}

export function createLunaSseClient(options: SseClientOptions) {
  let source: EventSource | null = null;
  let closed = false;
  let verifyingAuth = false;
  let retryTimer: ReturnType<typeof setTimeout> | null = null;
  let retryAttempt = 0;
  let hasConnectedOnce = false;

  const clearRetry = () => {
    if (retryTimer !== null) {
      clearTimeout(retryTimer);
      retryTimer = null;
    }
  };

  const cleanup = () => {
    closed = true;
    clearRetry();
    if (source) {
      source.close();
      source = null;
    }
    if (typeof window !== "undefined") {
      window.removeEventListener("online", handleOnline);
      window.removeEventListener("offline", handleOffline);
    }
    if (typeof document !== "undefined") {
      document.removeEventListener("visibilitychange", handleVisibility);
    }
  };

  const scheduleReconnect = () => {
    if (closed) return;
    options.onStateChange("reconnecting");
    const delay = Math.min(15_000, 1000 * Math.pow(1.6, retryAttempt));
    retryAttempt += 1;
    retryTimer = setTimeout(connect, delay);
  };

  const handleAuthOrReconnect = async () => {
    if (closed || verifyingAuth) return;
    verifyingAuth = true;
    try {
      const checkAuth = options.checkAuthStatus ?? (() => lunaApi.getAuthStatus());
      const status = await checkAuth();
      if (closed) return;
      if (status.authenticated === false) {
        cleanup();
        options.onStateChange("offline");
        options.onAuthExpired?.();
        return;
      }
      scheduleReconnect();
    } catch (err) {
      if (closed) return;
      if (err instanceof LunaApiError && (err.isAuthError || err.status === 401 || err.status === 403)) {
        cleanup();
        options.onStateChange("offline");
        options.onAuthExpired?.();
        return;
      }
      console.warn("[luna-web] SSE auth status check failed, falling back to backoff reconnect", err);
      scheduleReconnect();
    } finally {
      verifyingAuth = false;
    }
  };

  const connect = () => {
    if (closed) return;
    clearRetry();
    if (source) {
      source.close();
      source = null;
    }
    if (typeof navigator !== "undefined" && navigator.onLine === false) {
      options.onStateChange("offline");
      return;
    }
    options.onStateChange(hasConnectedOnce ? "reconnecting" : "connecting");

    const factory = options.createEventSource ?? ((url: string, init: EventSourceInit) => new EventSource(url, init));
    const es = factory("/api/events", { withCredentials: true });
    source = es;

    es.onopen = () => {
      const wasReconnect = hasConnectedOnce;
      hasConnectedOnce = true;
      retryAttempt = 0;
      options.onStateChange("connected");
      if (wasReconnect) {
        options.onReconnectSync?.();
      }
    };

    es.onmessage = (evt) => {
      if (!evt.data) return;
      try {
        const parsed = JSON.parse(evt.data) as SseEventEnvelope;
        if (parsed && typeof parsed === "object") {
          options.onEvent(parsed);
        }
      } catch (err) {
        console.debug("[luna-web] skipped non-JSON SSE payload", err);
      }
    };

    es.onerror = () => {
      if (closed) return;
      es.close();
      if (source === es) source = null;
      if (typeof navigator !== "undefined" && navigator.onLine === false) {
        options.onStateChange("offline");
        return;
      }
      void handleAuthOrReconnect();
    };
  };

  const handleOnline = () => {
    if (!closed && !source) {
      retryAttempt = 0;
      connect();
    }
  };

  const handleOffline = () => {
    if (!closed) {
      options.onStateChange("offline");
    }
  };

  const handleVisibility = () => {
    if (!closed && typeof document !== "undefined" && document.visibilityState === "visible") {
      if (!source || (typeof EventSource !== "undefined" && source.readyState === EventSource.CLOSED)) {
        retryAttempt = 0;
        connect();
      } else {
        options.onReconnectSync?.();
      }
    }
  };

  if (typeof window !== "undefined") {
    window.addEventListener("online", handleOnline);
    window.addEventListener("offline", handleOffline);
  }
  if (typeof document !== "undefined") {
    document.addEventListener("visibilitychange", handleVisibility);
  }

  connect();

  return {
    reconnectNow() {
      retryAttempt = 0;
      connect();
    },
    close() {
      cleanup();
    },
  };
}
