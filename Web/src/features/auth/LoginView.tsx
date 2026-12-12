import { useState } from "react";
import { ArrowRight, ChevronDown, ChevronUp, KeyRound, ShieldCheck } from "lucide-react";
import { useAuthStore } from "../../stores/authStore";

export function LoginView() {
  const { hasFeishuAuth, loading, error, pairWithCode, pairWithAppToken, clearError, checkStatus } =
    useAuthStore();
  const [code, setCode] = useState("");
  const [appKey, setAppKey] = useState("");
  const [showAdvanced, setShowAdvanced] = useState(false);

  const handleCodeSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    await pairWithCode(code);
  };

  const handleKeySubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    await pairWithAppToken(appKey);
  };

  return (
    <div
      className="flex min-h-full w-full items-center justify-center px-5 py-10"
      style={{ background: "var(--luna-bg)" }}
    >
      <div
        className="w-full max-w-[400px] rounded-[22px] p-7"
        style={{
          background: "var(--luna-surface-primary)",
          border: "0.5px solid var(--luna-border)",
        }}
      >
        <div className="mb-6 flex flex-col items-center text-center">
          <div
            className="mb-4 flex h-14 w-14 items-center justify-center rounded-[16px]"
            style={{
              background: "var(--luna-surface-secondary)",
              border: "0.5px solid var(--luna-hairline)",
            }}
          >
            <ShieldCheck className="h-7 w-7" style={{ color: "var(--luna-accent)" }} />
          </div>
          <h1 className="text-[22px] font-semibold tracking-tight" style={{ color: "var(--luna-text-primary)" }}>
            Luna Agent
          </h1>
          <p className="mt-1.5 text-[14px]" style={{ color: "var(--luna-text-secondary)" }}>
            连接你的主控电脑，打开即用随身助理
          </p>
        </div>

        {error && (
          <div
            className="mb-5 flex items-center justify-between gap-3 rounded-[14px] px-3.5 py-2.5 text-[13px]"
            style={{
              background: "color-mix(in srgb, var(--luna-status-error) 12%, transparent)",
              color: "var(--luna-status-error)",
            }}
          >
            <span>{error}</span>
            <button
              type="button"
              onClick={() => {
                clearError();
                void checkStatus();
              }}
              className="luna-pressable shrink-0 rounded-lg px-2.5 py-1 text-[12px] font-medium"
              style={{
                background: "var(--luna-surface-elevated)",
                color: "var(--luna-text-primary)",
              }}
            >
              重试
            </button>
          </div>
        )}

        {hasFeishuAuth && (
          <div className="mb-5">
            <a
              href="/auth/feishu/start"
              className="luna-pressable flex min-h-[48px] w-full items-center justify-center gap-2 rounded-[14px] px-4 text-[15px] font-medium text-white no-underline"
              style={{ background: "var(--luna-accent)" }}
            >
              <span>使用飞书一键登录</span>
              <ArrowRight className="h-4 w-4" />
            </a>
          </div>
        )}

        <form onSubmit={handleCodeSubmit} className="space-y-3">
          {hasFeishuAuth && (
            <div className="flex items-center gap-3 py-1">
              <div className="h-[0.5px] flex-1" style={{ background: "var(--luna-hairline)" }} />
              <span className="text-[12px]" style={{ color: "var(--luna-text-tertiary)" }}>
                或使用配对码连接
              </span>
              <div className="h-[0.5px] flex-1" style={{ background: "var(--luna-hairline)" }} />
            </div>
          )}

          <input
            type="text"
            value={code}
            onChange={(e) => {
              setCode(e.target.value);
              if (error) clearError();
            }}
            placeholder="输入配对码"
            autoComplete="one-time-code"
            className="min-h-[46px] w-full rounded-[14px] px-4 text-[15px] outline-none"
            style={{
              background: "var(--luna-bg)",
              color: "var(--luna-text-primary)",
              border: "0.5px solid var(--luna-border)",
            }}
          />

          <button
            type="submit"
            disabled={loading || !code.trim()}
            className="luna-pressable flex min-h-[46px] w-full items-center justify-center gap-2 rounded-[14px] px-4 text-[15px] font-medium disabled:opacity-45"
            style={{
              background: hasFeishuAuth ? "var(--luna-surface-elevated)" : "var(--luna-accent)",
              color: hasFeishuAuth ? "var(--luna-text-primary)" : "#FFFFFF",
            }}
          >
            <span>{loading ? "正在连接电脑…" : "开始连接"}</span>
          </button>
        </form>

        <div className="mt-5 pt-4" style={{ borderTop: "0.5px solid var(--luna-hairline)" }}>
          <button
            type="button"
            onClick={() => setShowAdvanced((v) => !v)}
            className="flex w-full items-center justify-between text-[13px]"
            style={{ color: "var(--luna-text-secondary)" }}
          >
            <span className="flex items-center gap-1.5">
              <KeyRound className="h-3.5 w-3.5" />
              更多连接方式
            </span>
            {showAdvanced ? <ChevronUp className="h-4 w-4" /> : <ChevronDown className="h-4 w-4" />}
          </button>

          {showAdvanced && (
            <form onSubmit={handleKeySubmit} className="mt-3 space-y-2.5">
              <input
                type="password"
                value={appKey}
                onChange={(e) => {
                  setAppKey(e.target.value);
                  if (error) clearError();
                }}
                placeholder="粘贴长期连接密钥"
                autoComplete="off"
                className="min-h-[44px] w-full rounded-[12px] px-3.5 text-[14px] outline-none"
                style={{
                  background: "var(--luna-bg)",
                  color: "var(--luna-text-primary)",
                  border: "0.5px solid var(--luna-border)",
                }}
              />
              <button
                type="submit"
                disabled={loading || !appKey.trim()}
                className="luna-pressable min-h-[44px] w-full rounded-[12px] px-4 text-[14px] font-medium disabled:opacity-45"
                style={{
                  background: "var(--luna-surface-elevated)",
                  color: "var(--luna-text-primary)",
                }}
              >
                用密钥登录
              </button>
            </form>
          )}
        </div>
      </div>
    </div>
  );
}
