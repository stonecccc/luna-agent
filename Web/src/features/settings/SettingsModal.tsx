import { LogOut, Monitor, Moon, Sun, X } from "lucide-react";
import type { ViewportTier } from "../../api/types";
import { useAuthStore } from "../../stores/authStore";
import { type ThemePreference, useUiStore } from "../../stores/uiStore";

export function SettingsModal({ tier }: { tier: ViewportTier }) {
  const open = useUiStore((s) => s.settingsOpen);
  const setOpen = useUiStore((s) => s.setSettingsOpen);
  const theme = useUiStore((s) => s.theme);
  const setTheme = useUiStore((s) => s.setTheme);
  const enterToSend = useUiStore((s) => s.enterToSend);
  const setEnterToSend = useUiStore((s) => s.setEnterToSend);
  const fontScale = useUiStore((s) => s.fontScale);
  const adjustFontScale = useUiStore((s) => s.adjustFontScale);
  const resetFontScale = useUiStore((s) => s.resetFontScale);
  const logout = useAuthStore((s) => s.logout);

  if (!open) return null;

  const isSheet = tier === "ios";
  const themes: Array<{ id: ThemePreference; label: string; icon: React.ReactNode }> = [
    { id: "system", label: "跟随系统", icon: <Monitor className="h-4 w-4" /> },
    { id: "dark", label: "深色", icon: <Moon className="h-4 w-4" /> },
    { id: "light", label: "浅色", icon: <Sun className="h-4 w-4" /> },
  ];

  return (
    <div
      className={`fixed inset-0 z-50 flex ${isSheet ? "items-end" : "items-center justify-center p-4"}`}
      style={{ background: "rgba(0, 0, 0, 0.56)" }}
      onClick={() => setOpen(false)}
    >
      <div
        className={`w-full ${isSheet ? "rounded-t-[24px] pb-8" : "max-w-[460px] rounded-[22px]"} p-5`}
        style={{
          background: "var(--luna-surface-primary)",
          border: "0.5px solid var(--luna-border)",
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="mb-5 flex items-center justify-between">
          <h3 className="text-[17px] font-semibold" style={{ color: "var(--luna-text-primary)" }}>
            设置
          </h3>
          <button
            type="button"
            onClick={() => setOpen(false)}
            aria-label="关闭设置"
            className="luna-pressable flex h-9 w-9 items-center justify-center rounded-full"
            style={{
              background: "var(--luna-surface-elevated)",
              color: "var(--luna-text-primary)",
            }}
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="space-y-5">
          <div>
            <div className="mb-2 text-[13px]" style={{ color: "var(--luna-text-secondary)" }}>
              外观主题
            </div>
            <div className="grid grid-cols-3 gap-2">
              {themes.map((t) => {
                const active = theme === t.id;
                return (
                  <button
                    key={t.id}
                    type="button"
                    onClick={() => setTheme(t.id)}
                    className="luna-pressable flex min-h-[44px] items-center justify-center gap-1.5 rounded-[12px] text-[13px] font-medium"
                    style={{
                      background: active ? "var(--luna-accent)" : "var(--luna-surface-elevated)",
                      color: active ? "#FFFFFF" : "var(--luna-text-primary)",
                    }}
                  >
                    {t.icon}
                    <span>{t.label}</span>
                  </button>
                );
              })}
            </div>
          </div>

          {tier !== "ios" && (
            <div className="flex items-center justify-between py-1">
              <div>
                <div className="text-[14px] font-medium">按回车键直接发送</div>
                <div className="text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
                  关闭后按 Shift+回车 或 ⌘+回车 发送
                </div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={enterToSend}
                onClick={() => setEnterToSend(!enterToSend)}
                className="h-7 w-12 rounded-full p-0.5 transition-colors"
                style={{
                  background: enterToSend ? "var(--luna-accent)" : "var(--luna-surface-elevated)",
                }}
              >
                <div
                  className="h-6 w-6 rounded-full bg-white transition-transform"
                  style={{ transform: enterToSend ? "translateX(20px)" : "translateX(0)" }}
                />
              </button>
            </div>
          )}

          {tier === "mac" && (
            <div className="flex items-center justify-between py-1">
              <div className="text-[14px] font-medium">
                正文大小（{Math.round(fontScale * 100)}%）
              </div>
              <div className="flex items-center gap-1.5">
                <button
                  type="button"
                  onClick={() => adjustFontScale(-0.05)}
                  className="luna-pressable h-8 w-8 rounded-lg text-[14px]"
                  style={{ background: "var(--luna-surface-elevated)" }}
                >
                  -
                </button>
                <button
                  type="button"
                  onClick={resetFontScale}
                  className="luna-pressable h-8 rounded-lg px-2.5 text-[12px]"
                  style={{ background: "var(--luna-surface-elevated)" }}
                >
                  恢复
                </button>
                <button
                  type="button"
                  onClick={() => adjustFontScale(0.05)}
                  className="luna-pressable h-8 w-8 rounded-lg text-[14px]"
                  style={{ background: "var(--luna-surface-elevated)" }}
                >
                  +
                </button>
              </div>
            </div>
          )}

          <div className="pt-3" style={{ borderTop: "0.5px solid var(--luna-hairline)" }}>
            <button
              type="button"
              onClick={async () => {
                setOpen(false);
                await logout();
              }}
              className="luna-pressable flex min-h-[44px] w-full items-center justify-center gap-2 rounded-[14px] text-[14px] font-medium"
              style={{
                background: "color-mix(in srgb, var(--luna-status-error) 12%, transparent)",
                color: "var(--luna-status-error)",
              }}
            >
              <LogOut className="h-4 w-4" />
              <span>退出当前连接</span>
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
