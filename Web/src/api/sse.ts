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
}

export function createLunaSseClient(options: SseClientOptions) {
  let source: EventSource | null = null;
  let closed = false;
  let retryTimer: number | null = null;
  let retryAttempt = 0;
  let hasConnectedOnce = false;

  const clearRetry = () => {
    if (retryTimer !== null) {
      window.clearTimeout(retryTimer);
      retryTimer = null;
    }
  };

  const connect = () => {
    if (closed) return;
    clearRetry();
    if (source) {
      source.close();
      source = null;
    }
    if (typeof navigator !== "undefined" && !navigator.onLine) {
      options.onStateChange("offline");
      return;
    }
    options.onStateChange(hasConnectedOnce ? "reconnecting" : "connecting");

    const es = new EventSource("/api/events", { withCredentials: true });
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
      } catch {
        // ignore heartbeat / non-JSON lines
      }
    };

    es.onerror = () => {
      if (closed) return;
      es.close();
      if (source === es) source = null;
      if (typeof navigator !== "undefined" && !navigator.onLine) {
        options.onStateChange("offline");
        return;
      }
      options.onStateChange("reconnecting");
      const delay = Math.min(15_000, 1000 * Math.pow(1.6, retryAttempt));
      retryAttempt += 1;
      retryTimer = window.setTimeout(connect, delay);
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
    if (!closed && document.visibilityState === "visible") {
      if (!source || source.readyState === EventSource.CLOSED) {
        retryAttempt = 0;
        connect();
      } else {
        options.onReconnectSync?.();
      }
    }
  };

  window.addEventListener("online", handleOnline);
  window.addEventListener("offline", handleOffline);
  document.addEventListener("visibilitychange", handleVisibility);

  connect();

  return {
    reconnectNow() {
      retryAttempt = 0;
      connect();
    },
    close() {
      closed = true;
      clearRetry();
      if (source) {
        source.close();
        source = null;
      }
      window.removeEventListener("online", handleOnline);
      window.removeEventListener("offline", handleOffline);
      document.removeEventListener("visibilitychange", handleVisibility);
    },
  };
}
