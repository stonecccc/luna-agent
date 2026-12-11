import assert from "node:assert/strict";
import test from "node:test";
import { LunaApiError } from "../src/api/client.ts";
import { createLunaSseClient, type SseConnectionState } from "../src/api/sse.ts";
import { resolveAttachmentUrl, sanitizeAttachmentUrl } from "../src/features/chat/attachmentUrl.ts";

class FakeEventSource {
  onopen: ((ev: Event) => unknown) | null = null;
  onmessage: ((ev: MessageEvent) => unknown) | null = null;
  onerror: ((ev: Event) => unknown) | null = null;
  readyState = 0;
  closed = false;

  close() {
    this.closed = true;
    this.readyState = 2;
  }
}

test("sanitizeAttachmentUrl 仅放行单斜杠相对路径及 http/https，阻断 XSS 与非法协议", () => {
  assert.equal(sanitizeAttachmentUrl("/api/attachments/file-1"), "/api/attachments/file-1");
  assert.equal(sanitizeAttachmentUrl("https://example.com/a.png"), "https://example.com/a.png");
  assert.equal(sanitizeAttachmentUrl("http://127.0.0.1:8899/f.pdf"), "http://127.0.0.1:8899/f.pdf");

  // 阻断 XSS 与协议相对路径
  assert.equal(sanitizeAttachmentUrl("javascript:alert(1)"), "");
  assert.equal(sanitizeAttachmentUrl("  JaVaScRiPt:alert(1)  "), "");
  assert.equal(sanitizeAttachmentUrl("data:text/html,<script>alert(1)</script>"), "");
  assert.equal(sanitizeAttachmentUrl("vbscript:msgbox(1)"), "");
  assert.equal(sanitizeAttachmentUrl("//evil.example/a.png"), "");
  assert.equal(sanitizeAttachmentUrl("/\\evil.example/a.png"), "");
  assert.equal(sanitizeAttachmentUrl("file:///etc/passwd"), "");
  assert.equal(sanitizeAttachmentUrl("relative/without/leading-slash.png"), "");
});

test("resolveAttachmentUrl 过滤危险 url/thumbUrl 且保留合法路径缩略图参数", () => {
  assert.equal(resolveAttachmentUrl({ url: "javascript:alert(1)" }), "");
  assert.equal(resolveAttachmentUrl({ thumbUrl: "data:image/svg+xml,<svg/>", url: "/api/attachments/1" }, true), "");
  assert.equal(resolveAttachmentUrl({ url: "/api/attachments/abc" }, true), "/api/attachments/abc?thumb=1");
  assert.equal(resolveAttachmentUrl({ key: "a/b.png" }, false), "/api/attachments/a%2Fb.png");
});

test("SSE onerror 核验 /auth/status 为未登录时立即关闭且停止重连", async () => {
  const created: FakeEventSource[] = [];
  const states: SseConnectionState[] = [];
  let authExpiredCount = 0;

  const client = createLunaSseClient({
    onEvent: () => {},
    onStateChange: (st) => states.push(st),
    onAuthExpired: () => {
      authExpiredCount += 1;
    },
    checkAuthStatus: async () => ({ authenticated: false }),
    createEventSource: () => {
      const es = new FakeEventSource();
      created.push(es);
      return es as unknown as EventSource;
    },
  });

  assert.equal(created.length, 1);
  created[0].onerror?.({} as Event);
  await new Promise((r) => setTimeout(r, 20));

  assert.equal(created[0].closed, true);
  assert.equal(authExpiredCount, 1);
  assert.equal(states.at(-1), "offline");
  assert.equal(created.length, 1);
  client.close();
});

test("SSE onerror 遇 401/403 鉴权异常时立即触发 onAuthExpired 且不重连", async () => {
  const created: FakeEventSource[] = [];
  let authExpiredCount = 0;

  const client = createLunaSseClient({
    onEvent: () => {},
    onStateChange: () => {},
    onAuthExpired: () => {
      authExpiredCount += 1;
    },
    checkAuthStatus: async () => {
      throw new LunaApiError("登录状态已失效", 401, { isAuthError: true });
    },
    createEventSource: () => {
      const es = new FakeEventSource();
      created.push(es);
      return es as unknown as EventSource;
    },
  });

  created[0].onerror?.({} as Event);
  await new Promise((r) => setTimeout(r, 20));

  assert.equal(authExpiredCount, 1);
  assert.equal(created.length, 1);
  client.close();
});

test("SSE onerror 但会话仍有效时进入 reconnecting 降级重试", async () => {
  const created: FakeEventSource[] = [];
  const states: SseConnectionState[] = [];
  let authExpiredCount = 0;

  const client = createLunaSseClient({
    onEvent: () => {},
    onStateChange: (st) => states.push(st),
    onAuthExpired: () => {
      authExpiredCount += 1;
    },
    checkAuthStatus: async () => ({ authenticated: true }),
    createEventSource: () => {
      const es = new FakeEventSource();
      created.push(es);
      return es as unknown as EventSource;
    },
  });

  created[0].onerror?.({} as Event);
  await new Promise((r) => setTimeout(r, 20));

  assert.equal(authExpiredCount, 0);
  assert.equal(states.at(-1), "reconnecting");
  client.close();
});
