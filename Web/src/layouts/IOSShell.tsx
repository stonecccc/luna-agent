import { useState } from "react";
import {
  ChevronDown,
  LayoutGrid,
  MessageSquare,
  MoreHorizontal,
  Settings,
  SquareKanban,
  X,
} from "lucide-react";
import type { MainTab } from "../api/types";
import { BoardView } from "../features/board/BoardView";
import { ChatPane } from "../features/chat/ChatPane";
import { InspectorDrawer } from "../features/chat/InspectorDrawer";
import { WorkbenchView } from "../features/workbench/WorkbenchView";
import { useKeyboardVisible } from "../hooks/useViewportTier";
import { useBotsStore } from "../stores/botsStore";
import { useThreadsStore } from "../stores/threadsStore";
import { useUiStore } from "../stores/uiStore";

export function IOSShell() {
  const bots = useBotsStore((s) => s.bots);
  const selectedBotId = useBotsStore((s) => s.selectedBotId);
  const selectBot = useBotsStore((s) => s.selectBot);
  const connectionState = useThreadsStore((s) => s.connectionState);

  const activeTab = useUiStore((s) => s.activeTab);
  const setActiveTab = useUiStore((s) => s.setActiveTab);
  const toggleInspector = useUiStore((s) => s.toggleInspector);
  const setSettingsOpen = useUiStore((s) => s.setSettingsOpen);

  const keyboardVisible = useKeyboardVisible();
  const [botSheetOpen, setBotSheetOpen] = useState(false);

  const selectedBot = bots.find((b) => b.id === selectedBotId) || bots[0] || null;
  const busyCount = bots.filter((b) => b.busy).length;

  const statusColor =
    connectionState === "connected"
      ? "var(--luna-status-online)"
      : connectionState === "offline"
        ? "var(--luna-status-error)"
        : "var(--luna-status-busy)";

  const tabs: Array<{ id: MainTab; label: string; icon: React.ReactNode; badge?: number }> = [
    { id: "workbench", label: "工作台", icon: <LayoutGrid className="h-5 w-5" /> },
    { id: "chat", label: "智能助理", icon: <MessageSquare className="h-5 w-5" /> },
    { id: "board", label: "看板", icon: <SquareKanban className="h-5 w-5" />, badge: busyCount },
  ];

  return (
    <div
      className="flex h-full w-full flex-col overflow-hidden"
      style={{
        background: "var(--luna-bg)",
        paddingTop: "env(safe-area-inset-top)",
      }}
    >
      {/* ≤44px 紧凑顶栏（主操作严格 ≤3 个） */}
      <header
        className="luna-glass flex h-11 shrink-0 items-center justify-between px-3"
        style={{ borderBottom: "0.5px solid var(--luna-hairline)" }}
      >
        <button
          type="button"
          onClick={() => setBotSheetOpen(true)}
          className="luna-pressable flex min-h-[40px] max-w-[68%] items-center gap-2 rounded-full px-2"
        >
          <span className="h-2 w-2 shrink-0 rounded-full" style={{ background: statusColor }} />
          <span className="truncate text-[15px] font-semibold">
            {activeTab === "chat"
              ? selectedBot?.name || "智能助理"
              : activeTab === "board"
                ? "任务看板"
                : "工作台"}
          </span>
          {activeTab === "chat" && bots.length > 1 && (
            <ChevronDown className="h-4 w-4 shrink-0" style={{ color: "var(--luna-text-secondary)" }} />
          )}
        </button>

        <div className="flex items-center gap-0.5">
          {activeTab === "chat" && (
            <button
              type="button"
              onClick={toggleInspector}
              aria-label="助手操作"
              className="luna-pressable flex h-10 w-10 items-center justify-center rounded-full"
              style={{ color: "var(--luna-text-secondary)" }}
            >
              <MoreHorizontal className="h-5 w-5" />
            </button>
          )}
          <button
            type="button"
            onClick={() => setSettingsOpen(true)}
            aria-label="设置"
            className="luna-pressable flex h-10 w-10 items-center justify-center rounded-full"
            style={{ color: "var(--luna-text-secondary)" }}
          >
            <Settings className="h-5 w-5" />
          </button>
        </div>
      </header>

      {/* 主内容流 */}
      <main className="flex min-h-0 flex-1 flex-col">
        {activeTab === "chat" && (
          <>
            <ChatPane bot={selectedBot} tier="ios" />
            <InspectorDrawer bot={selectedBot} tier="ios" />
          </>
        )}
        {activeTab === "board" && <BoardView />}
        {activeTab === "workbench" && <WorkbenchView />}
      </main>

      {/* 底部全宽 3-Tab 毛玻璃栏（软键盘弹出自动隐藏） */}
      {!keyboardVisible && (
        <nav
          className="luna-glass grid shrink-0 grid-cols-3 pt-1.5"
          style={{
            borderTop: "0.5px solid var(--luna-hairline)",
            paddingBottom: "max(8px, env(safe-area-inset-bottom))",
          }}
        >
          {tabs.map((tab) => {
            const active = activeTab === tab.id;
            return (
              <button
                key={tab.id}
                type="button"
                onClick={() => setActiveTab(tab.id)}
                className="luna-pressable relative flex min-h-[44px] flex-col items-center justify-center gap-0.5 text-[11px] font-medium"
                style={{
                  color: active ? "var(--luna-accent)" : "var(--luna-text-secondary)",
                }}
              >
                <span className="relative">
                  {tab.icon}
                  {tab.badge ? (
                    <span
                      className="absolute -right-2.5 -top-1 rounded-full px-1 text-[10px] font-semibold text-white"
                      style={{ background: "var(--luna-status-busy)" }}
                    >
                      {tab.badge}
                    </span>
                  ) : null}
                </span>
                <span>{tab.label}</span>
              </button>
            );
          })}
        </nav>
      )}

      {/* 手机端底部切换助手 Sheet */}
      {botSheetOpen && (
        <div
          className="fixed inset-0 z-50 flex items-end"
          style={{ background: "rgba(0, 0, 0, 0.52)" }}
          onClick={() => setBotSheetOpen(false)}
        >
          <div
            className="max-h-[70vh] w-full overflow-y-auto rounded-t-[24px] p-4 pb-8"
            style={{ background: "var(--luna-surface-primary)" }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="mb-3 flex items-center justify-between px-1">
              <span className="text-[16px] font-semibold">切换助手</span>
              <button
                type="button"
                onClick={() => setBotSheetOpen(false)}
                aria-label="关闭"
                className="flex h-8 w-8 items-center justify-center rounded-full"
                style={{ background: "var(--luna-surface-elevated)" }}
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <div className="space-y-1">
              {bots.map((bot, idx) => {
                const active = selectedBot?.id === bot.id;
                const isPrimary = Boolean(bot.isPrimary || bot.isChief || idx === 0);
                return (
                  <button
                    key={bot.id}
                    type="button"
                    onClick={() => {
                      selectBot(bot.id);
                      setActiveTab("chat");
                      setBotSheetOpen(false);
                    }}
                    className="luna-pressable flex min-h-[48px] w-full items-center justify-between rounded-[14px] px-3.5 text-left"
                    style={{
                      background: active ? "var(--luna-accent-soft)" : "transparent",
                    }}
                  >
                    <div className="min-w-0">
                      <div className="flex items-center gap-1.5 text-[15px] font-medium">
                        <span className="truncate">{bot.name}</span>
                        {isPrimary && (
                          <span
                            className="rounded px-1 text-[10px]"
                            style={{
                              background: "var(--luna-accent-soft)",
                              color: "var(--luna-accent)",
                            }}
                          >
                            主
                          </span>
                        )}
                      </div>
                      {bot.role && (
                        <div className="truncate text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
                          {bot.role}
                        </div>
                      )}
                    </div>
                    {bot.busy && (
                      <span
                        className="ml-2 h-2.5 w-2.5 shrink-0 rounded-full"
                        style={{ background: "var(--luna-status-busy)" }}
                      />
                    )}
                  </button>
                );
              })}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
