import { useMemo, useState } from "react";
import { LayoutGrid, MessageSquare, Search, Settings, SquareKanban } from "lucide-react";
import { useBotsStore } from "../../stores/botsStore";
import { useUiStore } from "../../stores/uiStore";

export function CommandPalette() {
  const open = useUiStore((s) => s.commandOpen);
  const setOpen = useUiStore((s) => s.setCommandOpen);
  const setActiveTab = useUiStore((s) => s.setActiveTab);
  const setSettingsOpen = useUiStore((s) => s.setSettingsOpen);
  const bots = useBotsStore((s) => s.bots);
  const selectBot = useBotsStore((s) => s.selectBot);

  const [query, setQuery] = useState("");

  const filteredBots = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return bots.slice(0, 8);
    return bots.filter(
      (b) =>
        b.name.toLowerCase().includes(q) ||
        (b.role || "").toLowerCase().includes(q),
    );
  }, [bots, query]);

  if (!open) return null;

  const close = () => {
    setQuery("");
    setOpen(false);
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-start justify-center pt-[14vh] px-4"
      style={{ background: "rgba(0, 0, 0, 0.55)" }}
      onClick={close}
    >
      <div
        className="w-full max-w-[520px] overflow-hidden rounded-[20px]"
        style={{
          background: "var(--luna-surface-primary)",
          border: "0.5px solid var(--luna-border)",
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <div
          className="flex items-center gap-2.5 px-4 py-3"
          style={{ borderBottom: "0.5px solid var(--luna-hairline)" }}
        >
          <Search className="h-4 w-4 shrink-0" style={{ color: "var(--luna-text-secondary)" }} />
          <input
            autoFocus
            type="text"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="快速跳转助手或页面…"
            className="w-full bg-transparent text-[15px] outline-none"
            style={{ color: "var(--luna-text-primary)" }}
          />
        </div>

        <div className="max-h-[360px] overflow-y-auto p-2">
          <div className="px-2.5 py-1.5 text-[11px] font-medium" style={{ color: "var(--luna-text-tertiary)" }}>
            快捷切换
          </div>
          <div className="grid grid-cols-3 gap-1.5 px-1 pb-2">
            <button
              type="button"
              onClick={() => {
                setActiveTab("chat");
                close();
              }}
              className="luna-pressable flex items-center gap-2 rounded-[10px] px-3 py-2 text-[13px]"
              style={{ background: "var(--luna-surface-secondary)" }}
            >
              <MessageSquare className="h-4 w-4" style={{ color: "var(--luna-accent)" }} />
              <span>智能助理</span>
            </button>
            <button
              type="button"
              onClick={() => {
                setActiveTab("board");
                close();
              }}
              className="luna-pressable flex items-center gap-2 rounded-[10px] px-3 py-2 text-[13px]"
              style={{ background: "var(--luna-surface-secondary)" }}
            >
              <SquareKanban className="h-4 w-4" style={{ color: "var(--luna-accent)" }} />
              <span>任务看板</span>
            </button>
            <button
              type="button"
              onClick={() => {
                setActiveTab("workbench");
                close();
              }}
              className="luna-pressable flex items-center gap-2 rounded-[10px] px-3 py-2 text-[13px]"
              style={{ background: "var(--luna-surface-secondary)" }}
            >
              <LayoutGrid className="h-4 w-4" style={{ color: "var(--luna-accent)" }} />
              <span>工作台</span>
            </button>
          </div>

          <div className="px-2.5 py-1.5 text-[11px] font-medium" style={{ color: "var(--luna-text-tertiary)" }}>
            助手列表
          </div>
          {filteredBots.map((bot) => (
            <button
              key={bot.id}
              type="button"
              onClick={() => {
                selectBot(bot.id);
                setActiveTab("chat");
                close();
              }}
              className="flex w-full items-center justify-between rounded-[12px] px-3 py-2.5 text-left text-[14px] hover:opacity-90"
            >
              <div className="min-w-0">
                <div className="truncate font-medium">{bot.name}</div>
                {bot.role && (
                  <div className="truncate text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
                    {bot.role}
                  </div>
                )}
              </div>
              {bot.busy && (
                <span
                  className="ml-2 h-2 w-2 shrink-0 rounded-full"
                  style={{ background: "var(--luna-status-busy)" }}
                />
              )}
            </button>
          ))}

          <button
            type="button"
            onClick={() => {
              close();
              setSettingsOpen(true);
            }}
            className="mt-1 flex w-full items-center gap-2 rounded-[12px] px-3 py-2.5 text-left text-[13px]"
            style={{
              color: "var(--luna-text-secondary)",
              borderTop: "0.5px solid var(--luna-hairline)",
            }}
          >
            <Settings className="h-4 w-4" />
            <span>打开设置</span>
          </button>
        </div>
      </div>
    </div>
  );
}
