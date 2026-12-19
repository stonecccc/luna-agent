import { useEffect, useState } from "react";
import { RefreshCw } from "lucide-react";
import { lunaApi, LunaApiError } from "../../api/client";
import type { BoardSnapshot } from "../../api/types";
import { useBotsStore } from "../../stores/botsStore";
import { useUiStore } from "../../stores/uiStore";

export function BoardView() {
  const [data, setData] = useState<BoardSnapshot | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const selectBot = useBotsStore((s) => s.selectBot);
  const setActiveTab = useUiStore((s) => s.setActiveTab);

  const load = async () => {
    setLoading(true);
    setError(null);
    try {
      const snap = await lunaApi.getBoard();
      setData(snap);
    } catch (err) {
      setError(err instanceof LunaApiError ? err.message : "没能获取任务看板，点这里重试。");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load();
  }, []);

  const items = [
    ...(data?.cards || []).map((c) => ({
      id: c.id,
      title: c.title || "未命名任务",
      status: c.status || "进行中",
      botName: c.botName || "",
      botId: c.botId || "",
      summary: c.summary || "",
    })),
    ...(data?.threads || []).map((t) => ({
      id: t.id,
      title: t.title || "协作任务",
      status: t.status || "进行中",
      botName: t.botName || "",
      botId: t.botId || "",
      summary: t.resultSummary || "",
    })),
  ];

  return (
    <div className="flex flex-1 flex-col overflow-y-auto px-4 py-5 sm:px-6">
      <div className="luna-readable space-y-4">
        <div className="flex items-center justify-between">
          <h2 className="text-[19px] font-semibold" style={{ color: "var(--luna-text-primary)" }}>
            任务看板
          </h2>
          <button
            type="button"
            onClick={() => void load()}
            className="luna-pressable flex min-h-[38px] items-center gap-1.5 rounded-[12px] px-3 text-[13px]"
            style={{
              background: "var(--luna-surface-primary)",
              color: "var(--luna-text-secondary)",
              border: "0.5px solid var(--luna-hairline)",
            }}
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? "animate-spin" : ""}`} />
            <span>刷新</span>
          </button>
        </div>

        {error && (
          <div
            className="flex items-center justify-between rounded-[16px] px-4 py-3 text-[13px]"
            style={{
              background: "color-mix(in srgb, var(--luna-status-error) 12%, transparent)",
              color: "var(--luna-status-error)",
            }}
          >
            <span>{error}</span>
            <button
              type="button"
              onClick={() => void load()}
              className="rounded-lg px-3 py-1 text-[12px] font-medium"
              style={{
                background: "var(--luna-surface-elevated)",
                color: "var(--luna-text-primary)",
              }}
            >
              重试
            </button>
          </div>
        )}

        {!loading && !error && items.length === 0 && (
          <div
            className="rounded-[20px] p-8 text-center text-[14px]"
            style={{
              background: "var(--luna-surface-primary)",
              color: "var(--luna-text-secondary)",
            }}
          >
            当前没有进行中的看板任务
          </div>
        )}

        <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
          {items.slice(0, 30).map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => {
                if (item.botId) {
                  selectBot(item.botId);
                  setActiveTab("chat");
                }
              }}
              className="luna-pressable flex flex-col items-start rounded-[18px] p-4 text-left"
              style={{
                background: "var(--luna-surface-primary)",
                border: "0.5px solid var(--luna-border)",
              }}
            >
              <div className="flex w-full items-center justify-between gap-2">
                <span className="truncate text-[15px] font-medium" style={{ color: "var(--luna-text-primary)" }}>
                  {item.title}
                </span>
                <span
                  className="shrink-0 rounded-full px-2 py-0.5 text-[11px]"
                  style={{
                    background: "var(--luna-surface-elevated)",
                    color: "var(--luna-text-secondary)",
                  }}
                >
                  {item.status}
                </span>
              </div>
              {item.summary && (
                <p
                  className="mt-1.5 line-clamp-2 text-[13px]"
                  style={{ color: "var(--luna-text-secondary)" }}
                >
                  {item.summary}
                </p>
              )}
              {item.botName && (
                <span className="mt-2 text-[12px]" style={{ color: "var(--luna-accent)" }}>
                  {item.botName}
                </span>
              )}
            </button>
          ))}
        </div>
      </div>
    </div>
  );
}
