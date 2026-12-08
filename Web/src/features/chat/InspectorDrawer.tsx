import { PlusCircle, X } from "lucide-react";
import type { BotSummary, ViewportTier } from "../../api/types";
import { useThreadsStore } from "../../stores/threadsStore";
import { useUiStore } from "../../stores/uiStore";

export function InspectorDrawer({
  bot,
  tier,
}: {
  bot: BotSummary | null;
  tier: ViewportTier;
}) {
  const open = useUiStore((s) => s.inspectorOpen);
  const setOpen = useUiStore((s) => s.setInspectorOpen);
  const startFresh = useThreadsStore((s) => s.startFresh);
  const connectionState = useThreadsStore((s) => s.connectionState);

  if (!open || !bot) return null;

  const content = (
    <div className="flex h-full flex-col p-4">
      <div className="mb-4 flex items-center justify-between">
        <span className="text-[15px] font-semibold">助手详情</span>
        <button
          type="button"
          onClick={() => setOpen(false)}
          aria-label="关闭详情"
          className="luna-pressable flex h-8 w-8 items-center justify-center rounded-full"
          style={{ background: "var(--luna-surface-elevated)" }}
        >
          <X className="h-4 w-4" />
        </button>
      </div>

      <div className="space-y-4 text-[14px]">
        <div>
          <div className="text-[16px] font-semibold">{bot.name}</div>
          {bot.role && (
            <div className="mt-1 text-[13px]" style={{ color: "var(--luna-text-secondary)" }}>
              {bot.role}
            </div>
          )}
        </div>

        <div
          className="space-y-2 py-3 text-[13px]"
          style={{
            borderTop: "0.5px solid var(--luna-hairline)",
            borderBottom: "0.5px solid var(--luna-hairline)",
          }}
        >
          <div className="flex justify-between">
            <span style={{ color: "var(--luna-text-secondary)" }}>连接状态</span>
            <span
              style={{
                color:
                  connectionState === "connected"
                    ? "var(--luna-status-online)"
                    : "var(--luna-status-busy)",
              }}
            >
              {connectionState === "connected" ? "已连上电脑" : "正在重连"}
            </span>
          </div>
          <div className="flex justify-between">
            <span style={{ color: "var(--luna-text-secondary)" }}>当前状态</span>
            <span>{bot.busy ? "正在处理任务" : "随时待命"}</span>
          </div>
        </div>

        <button
          type="button"
          onClick={async () => {
            await startFresh(bot.id);
            if (tier !== "mac") setOpen(false);
          }}
          className="luna-pressable flex min-h-[44px] w-full items-center justify-center gap-2 rounded-[12px] text-[14px] font-medium"
          style={{
            background: "var(--luna-surface-elevated)",
            color: "var(--luna-text-primary)",
          }}
        >
          <PlusCircle className="h-4 w-4" />
          <span>开启新对话</span>
        </button>
      </div>
    </div>
  );

  // Desktop: fixed right panel
  if (tier === "mac") {
    return (
      <aside
        className="h-full w-[280px] shrink-0 overflow-y-auto"
        style={{
          background: "var(--luna-surface-primary)",
          borderLeft: "0.5px solid var(--luna-hairline)",
        }}
      >
        {content}
      </aside>
    );
  }

  // iPad slide-over / iOS bottom sheet
  const isBottom = tier === "ios";
  return (
    <div
      className={`fixed inset-0 z-40 flex ${isBottom ? "items-end" : "justify-end"}`}
      style={{ background: "rgba(0, 0, 0, 0.48)" }}
      onClick={() => setOpen(false)}
    >
      <div
        className={isBottom ? "w-full rounded-t-[24px] pb-6" : "h-full w-[320px]"}
        style={{
          background: "var(--luna-surface-primary)",
          borderLeft: isBottom ? undefined : "0.5px solid var(--luna-border)",
        }}
        onClick={(e) => e.stopPropagation()}
      >
        {content}
      </div>
    </div>
  );
}
