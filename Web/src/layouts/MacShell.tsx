import { useState } from "react";
import {
  ChevronDown,
  ChevronRight,
  LayoutGrid,
  MessageSquare,
  PanelRight,
  Search,
  Settings,
  SquareKanban,
} from "lucide-react";
import type { MainTab } from "../api/types";
import { BoardView } from "../features/board/BoardView";
import { ChatPane } from "../features/chat/ChatPane";
import { InspectorDrawer } from "../features/chat/InspectorDrawer";
import { WorkbenchView } from "../features/workbench/WorkbenchView";
import { useBotsStore } from "../stores/botsStore";
import { useThreadsStore } from "../stores/threadsStore";
import { useUiStore } from "../stores/uiStore";

export function MacShell() {
  const bots = useBotsStore((s) => s.bots);
  const selectedBotId = useBotsStore((s) => s.selectedBotId);
  const selectBot = useBotsStore((s) => s.selectBot);
  const connectionState = useThreadsStore((s) => s.connectionState);

  const activeTab = useUiStore((s) => s.activeTab);
  const setActiveTab = useUiStore((s) => s.setActiveTab);
  const toggleInspector = useUiStore((s) => s.toggleInspector);
  const setSettingsOpen = useUiStore((s) => s.setSettingsOpen);
  const setCommandOpen = useUiStore((s) => s.setCommandOpen);

  const [showAllBots, setShowAllBots] = useState(false);

  const selectedBot = bots.find((b) => b.id === selectedBotId) || bots[0] || null;
  const busyCount = bots.filter((b) => b.busy).length;
  const visibleBots = showAllBots ? bots : bots.slice(0, 8);

  const navItems: Array<{ id: MainTab; label: string; icon: React.ReactNode; badge?: number }> = [
    { id: "chat", label: "智能助理", icon: <MessageSquare className="h-4 w-4" /> },
    { id: "board", label: "任务看板", icon: <SquareKanban className="h-4 w-4" />, badge: busyCount },
    { id: "workbench", label: "工作台", icon: <LayoutGrid className="h-4 w-4" /> },
  ];

  const statusColor =
    connectionState === "connected"
      ? "var(--luna-status-online)"
      : connectionState === "offline"
        ? "var(--luna-status-error)"
        : "var(--luna-status-busy)";
  const statusText =
    connectionState === "connected"
      ? "主控在线"
      : connectionState === "offline"
        ? "网络已断开"
        : "正在连接…";

  return (
    <div className="flex h-full w-full overflow-hidden" style={{ background: "var(--luna-bg)" }}>
      {/* 单层 248px 左侧导航栏（主导航 + 机器人分组合二为一，绝无双侧栏套娃） */}
      <aside
        className="flex h-full w-[248px] shrink-0 flex-col"
        style={{
          background: "var(--luna-surface-primary)",
          borderRight: "0.5px solid var(--luna-hairline)",
        }}
      >
        <div className="flex h-12 items-center justify-between px-4">
          <span className="text-[15px] font-semibold tracking-tight">Luna Agent</span>
          <button
            type="button"
            onClick={() => setCommandOpen(true)}
            aria-label="快速跳转"
            title="快速跳转 (⌘K)"
            className="luna-pressable flex h-7 w-7 items-center justify-center rounded-lg"
            style={{ color: "var(--luna-text-secondary)" }}
          >
            <Search className="h-4 w-4" />
          </button>
        </div>

        {/* 主导航 */}
        <nav className="space-y-0.5 px-2.5">
          {navItems.map((item) => {
            const active = activeTab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setActiveTab(item.id)}
                className="luna-pressable flex w-full items-center justify-between rounded-[10px] px-3 py-2 text-[14px] font-medium"
                style={{
                  background: active ? "var(--luna-accent-soft)" : "transparent",
                  color: active ? "var(--luna-accent)" : "var(--luna-text-primary)",
                }}
              >
                <span className="flex items-center gap-2.5">
                  {item.icon}
                  <span>{item.label}</span>
                </span>
                {item.badge ? (
                  <span
                    className="rounded-full px-1.5 py-0.5 text-[11px] font-semibold text-white"
                    style={{ background: "var(--luna-status-busy)" }}
                  >
                    {item.badge}
                  </span>
                ) : null}
              </button>
            );
          })}
        </nav>

        {/* 机器人分组 */}
        <div className="mt-4 flex min-h-0 flex-1 flex-col px-2.5">
          <div
            className="mb-1.5 flex items-center justify-between px-3 text-[11px] font-medium"
            style={{ color: "var(--luna-text-tertiary)" }}
          >
            <span>团队助手</span>
            <span>{bots.length}</span>
          </div>

          <div className="flex-1 space-y-0.5 overflow-y-auto pb-2">
            {visibleBots.map((bot, idx) => {
              const active = activeTab === "chat" && selectedBot?.id === bot.id;
              const isPrimary = Boolean(bot.isPrimary || bot.isChief || idx === 0);
              return (
                <button
                  key={bot.id}
                  type="button"
                  onClick={() => {
                    selectBot(bot.id);
                    setActiveTab("chat");
                  }}
                  className="luna-pressable flex w-full items-center justify-between gap-2 rounded-[10px] px-3 py-2 text-left text-[13.5px]"
                  style={{
                    background: active ? "var(--luna-surface-secondary)" : "transparent",
                    color: "var(--luna-text-primary)",
                  }}
                >
                  <span className="flex min-w-0 items-center gap-2">
                    <span className="truncate font-medium">{bot.name}</span>
                    {isPrimary && (
                      <span
                        className="shrink-0 rounded px-1 py-0.2 text-[10px] font-medium"
                        style={{
                          background: "var(--luna-accent-soft)",
                          color: "var(--luna-accent)",
                        }}
                      >
                        主
                      </span>
                    )}
                  </span>
                  <span className="flex shrink-0 items-center gap-1.5">
                    {bot.busy && (
                      <span
                        className="h-2 w-2 rounded-full"
                        style={{ background: "var(--luna-status-busy)" }}
                      />
                    )}
                    {Boolean(bot.unread) && !active && (
                      <span
                        className="h-2 w-2 rounded-full"
                        style={{ background: "var(--luna-accent)" }}
                      />
                    )}
                  </span>
                </button>
              );
            })}

            {bots.length > 8 && (
              <button
                type="button"
                onClick={() => setShowAllBots((v) => !v)}
                className="flex w-full items-center gap-1.5 rounded-[10px] px-3 py-1.5 text-[12px]"
                style={{ color: "var(--luna-text-secondary)" }}
              >
                {showAllBots ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
                <span>{showAllBots ? "收起其余助手" : `展开其余 ${bots.length - 8} 位`}</span>
              </button>
            )}
          </div>
        </div>

        {/* 底部状态与设置 */}
        <div
          className="flex h-12 shrink-0 items-center justify-between px-3.5"
          style={{ borderTop: "0.5px solid var(--luna-hairline)" }}
        >
          <div className="flex items-center gap-2 text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
            <span className="h-2 w-2 rounded-full" style={{ background: statusColor }} />
            <span>{statusText}</span>
          </div>
          <button
            type="button"
            onClick={() => setSettingsOpen(true)}
            aria-label="打开设置"
            title="设置 (⌘,)"
            className="luna-pressable flex h-8 w-8 items-center justify-center rounded-lg"
            style={{ color: "var(--luna-text-secondary)" }}
          >
            <Settings className="h-4 w-4" />
          </button>
        </div>
      </aside>

      {/* 主区 */}
      <main className="flex min-w-0 flex-1 flex-col">
        {activeTab === "chat" && (
          <>
            <header
              className="flex h-12 shrink-0 items-center justify-between px-5"
              style={{ borderBottom: "0.5px solid var(--luna-hairline)" }}
            >
              <div className="flex min-w-0 items-center gap-2.5">
                <h1 className="truncate text-[15px] font-semibold">
                  {selectedBot?.name || "智能助理"}
                </h1>
                {selectedBot?.role && (
                  <span
                    className="hidden truncate text-[12.5px] lg:inline"
                    style={{ color: "var(--luna-text-secondary)" }}
                  >
                    {selectedBot.role}
                  </span>
                )}
              </div>

              <button
                type="button"
                onClick={toggleInspector}
                aria-label="切换详情栏"
                title="详情栏 (⌘\)"
                className="luna-pressable flex h-8 w-8 items-center justify-center rounded-lg"
                style={{ color: "var(--luna-text-secondary)" }}
              >
                <PanelRight className="h-4 w-4" />
              </button>
            </header>

            <div className="flex min-h-0 flex-1">
              <ChatPane bot={selectedBot} tier="mac" />
              <InspectorDrawer bot={selectedBot} tier="mac" />
            </div>
          </>
        )}

        {activeTab === "board" && <BoardView />}
        {activeTab === "workbench" && <WorkbenchView />}
      </main>
    </div>
  );
}
