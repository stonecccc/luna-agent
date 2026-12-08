import {
  LayoutGrid,
  MessageSquare,
  PanelLeft,
  PanelRight,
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

export function IPadShell() {
  const bots = useBotsStore((s) => s.bots);
  const selectedBotId = useBotsStore((s) => s.selectedBotId);
  const selectBot = useBotsStore((s) => s.selectBot);
  const connectionState = useThreadsStore((s) => s.connectionState);

  const activeTab = useUiStore((s) => s.activeTab);
  const setActiveTab = useUiStore((s) => s.setActiveTab);
  const ipadSidebarOpen = useUiStore((s) => s.ipadSidebarOpen);
  const toggleIpadSidebar = useUiStore((s) => s.toggleIpadSidebar);
  const toggleInspector = useUiStore((s) => s.toggleInspector);
  const setSettingsOpen = useUiStore((s) => s.setSettingsOpen);

  const selectedBot = bots.find((b) => b.id === selectedBotId) || bots[0] || null;
  const busyCount = bots.filter((b) => b.busy).length;

  // iPadOS 对齐 Tab 顺序：工作台 / 智能助理 / 看板
  const tabs: Array<{ id: MainTab; label: string; icon: React.ReactNode; badge?: number }> = [
    { id: "workbench", label: "工作台", icon: <LayoutGrid className="h-4 w-4" /> },
    { id: "chat", label: "智能助理", icon: <MessageSquare className="h-4 w-4" /> },
    { id: "board", label: "看板", icon: <SquareKanban className="h-4 w-4" />, badge: busyCount },
  ];

  const showAssistantColumn = activeTab === "chat" && ipadSidebarOpen && bots.length > 1;

  return (
    <div className="flex h-full w-full flex-col overflow-hidden" style={{ background: "var(--luna-bg)" }}>
      {/* iPadOS 自适应顶部导航栏（触控热区 ≥44px） */}
      <header
        className="luna-glass flex h-14 shrink-0 items-center justify-between px-4"
        style={{ borderBottom: "0.5px solid var(--luna-hairline)" }}
      >
        <div className="flex items-center gap-2">
          {activeTab === "chat" && bots.length > 1 && (
            <button
              type="button"
              onClick={toggleIpadSidebar}
              aria-label="切换全部助手栏"
              className="luna-pressable flex h-11 w-11 items-center justify-center rounded-xl"
              style={{ color: "var(--luna-text-primary)" }}
            >
              <PanelLeft className="h-5 w-5" />
            </button>
          )}
          <span
            className="h-2.5 w-2.5 rounded-full"
            style={{
              background:
                connectionState === "connected"
                  ? "var(--luna-status-online)"
                  : "var(--luna-status-busy)",
            }}
          />
          <span className="text-[15px] font-semibold">Luna Agent</span>
        </div>

        {/* 居中自适应胶囊 Tab */}
        <div
          className="flex items-center gap-1 rounded-full p-1"
          style={{ background: "var(--luna-surface-primary)" }}
        >
          {tabs.map((tab) => {
            const active = activeTab === tab.id;
            return (
              <button
                key={tab.id}
                type="button"
                onClick={() => setActiveTab(tab.id)}
                className="luna-pressable flex min-h-[38px] items-center gap-1.5 rounded-full px-4 text-[14px] font-medium"
                style={{
                  background: active ? "var(--luna-surface-elevated)" : "transparent",
                  color: active ? "var(--luna-accent)" : "var(--luna-text-secondary)",
                }}
              >
                {tab.icon}
                <span>{tab.label}</span>
                {tab.badge ? (
                  <span
                    className="rounded-full px-1.5 text-[11px] font-semibold text-white"
                    style={{ background: "var(--luna-status-busy)" }}
                  >
                    {tab.badge}
                  </span>
                ) : null}
              </button>
            );
          })}
        </div>

        <div className="flex items-center gap-1">
          {activeTab === "chat" && (
            <button
              type="button"
              onClick={toggleInspector}
              aria-label="打开详情"
              className="luna-pressable flex h-11 w-11 items-center justify-center rounded-xl"
              style={{ color: "var(--luna-text-secondary)" }}
            >
              <PanelRight className="h-5 w-5" />
            </button>
          )}
          <button
            type="button"
            onClick={() => setSettingsOpen(true)}
            aria-label="设置"
            className="luna-pressable flex h-11 w-11 items-center justify-center rounded-xl"
            style={{ color: "var(--luna-text-secondary)" }}
          >
            <Settings className="h-5 w-5" />
          </button>
        </div>
      </header>

      {/* 内容区：智能助理下 228px 可折叠「全部助手」分栏 + 对话主区 */}
      <div className="flex min-h-0 flex-1">
        {showAssistantColumn && (
          <aside
            className="flex h-full w-[228px] shrink-0 flex-col overflow-y-auto p-2.5"
            style={{
              background: "var(--luna-surface-primary)",
              borderRight: "0.5px solid var(--luna-hairline)",
            }}
          >
            <div
              className="mb-2 px-3 pt-1 text-[12px] font-medium"
              style={{ color: "var(--luna-text-tertiary)" }}
            >
              全部助手
            </div>
            <div className="space-y-1">
              {bots.map((bot, idx) => {
                const active = selectedBot?.id === bot.id;
                const isPrimary = Boolean(bot.isPrimary || bot.isChief || idx === 0);
                return (
                  <button
                    key={bot.id}
                    type="button"
                    onClick={() => selectBot(bot.id)}
                    className="luna-pressable flex min-h-[44px] w-full items-center justify-between gap-2 rounded-[12px] px-3 text-left text-[14px]"
                    style={{
                      background: active ? "var(--luna-accent-soft)" : "transparent",
                      color: active ? "var(--luna-accent)" : "var(--luna-text-primary)",
                    }}
                  >
                    <span className="flex min-w-0 items-center gap-1.5">
                      <span className="truncate font-medium">{bot.name}</span>
                      {isPrimary && (
                        <span className="shrink-0 text-[11px] opacity-75">主</span>
                      )}
                    </span>
                    {bot.busy && (
                      <span
                        className="h-2 w-2 shrink-0 rounded-full"
                        style={{ background: "var(--luna-status-busy)" }}
                      />
                    )}
                  </button>
                );
              })}
            </div>
          </aside>
        )}

        <main className="flex min-w-0 flex-1 flex-col">
          {activeTab === "chat" && (
            <>
              <ChatPane bot={selectedBot} tier="ipad" />
              <InspectorDrawer bot={selectedBot} tier="ipad" />
            </>
          )}
          {activeTab === "board" && <BoardView />}
          {activeTab === "workbench" && <WorkbenchView />}
        </main>
      </div>
    </div>
  );
}
