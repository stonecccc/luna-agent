import { useEffect, useState } from "react";
import { Laptop, RefreshCw } from "lucide-react";
import { lunaApi, LunaApiError } from "../../api/client";
import type { WorkbenchSnapshot } from "../../api/types";
import { useBotsStore } from "../../stores/botsStore";
import { useThreadsStore } from "../../stores/threadsStore";

export function WorkbenchView() {
  const [data, setData] = useState<WorkbenchSnapshot | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const bots = useBotsStore((s) => s.bots);
  const connectionState = useThreadsStore((s) => s.connectionState);

  const load = async () => {
    setLoading(true);
    setError(null);
    try {
      const snap = await lunaApi.getWorkbench();
      setData(snap);
    } catch (err) {
      setError(err instanceof LunaApiError ? err.message : "没能获取工作台信息，点这里重试。");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load();
  }, []);

  const busyCount = bots.filter((b) => b.busy).length;

  return (
    <div className="flex flex-1 flex-col overflow-y-auto px-4 py-5 sm:px-6">
      <div className="luna-readable space-y-4">
        <div className="flex items-center justify-between">
          <h2 className="text-[19px] font-semibold" style={{ color: "var(--luna-text-primary)" }}>
            工作台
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

        <div className="grid grid-cols-3 gap-3">
          <div
            className="rounded-[18px] p-4"
            style={{
              background: "var(--luna-surface-primary)",
              border: "0.5px solid var(--luna-border)",
            }}
          >
            <div className="text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
              主控状态
            </div>
            <div className="mt-1.5 flex items-center gap-1.5 text-[16px] font-semibold">
              <span
                className="h-2.5 w-2.5 rounded-full"
                style={{
                  background:
                    connectionState === "connected"
                      ? "var(--luna-status-online)"
                      : "var(--luna-status-busy)",
                }}
              />
              <span>{connectionState === "connected" ? "已连接" : "重连中"}</span>
            </div>
          </div>

          <div
            className="rounded-[18px] p-4"
            style={{
              background: "var(--luna-surface-primary)",
              border: "0.5px solid var(--luna-border)",
            }}
          >
            <div className="text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
              助手总数
            </div>
            <div className="mt-1.5 text-[20px] font-semibold">{bots.length}</div>
          </div>

          <div
            className="rounded-[18px] p-4"
            style={{
              background: "var(--luna-surface-primary)",
              border: "0.5px solid var(--luna-border)",
            }}
          >
            <div className="text-[12px]" style={{ color: "var(--luna-text-secondary)" }}>
              正在干活
            </div>
            <div className="mt-1.5 text-[20px] font-semibold">{busyCount}</div>
          </div>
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

        {Array.isArray(data?.devices) && data.devices.length > 0 && (
          <div
            className="rounded-[20px] p-4"
            style={{
              background: "var(--luna-surface-primary)",
              border: "0.5px solid var(--luna-border)",
            }}
          >
            <div className="mb-3 text-[14px] font-medium" style={{ color: "var(--luna-text-secondary)" }}>
              已连接设备
            </div>
            <div className="divide-y" style={{ borderColor: "var(--luna-hairline)" }}>
              {data.devices.map((dev, idx) => (
                <div key={dev.id || idx} className="flex items-center justify-between py-2.5 text-[14px]">
                  <span className="flex items-center gap-2">
                    <Laptop className="h-4 w-4" style={{ color: "var(--luna-text-secondary)" }} />
                    <span>{dev.name || "设备"}</span>
                  </span>
                  <span
                    className="text-[12px]"
                    style={{
                      color: dev.online ? "var(--luna-status-online)" : "var(--luna-text-tertiary)",
                    }}
                  >
                    {dev.online ? "在线" : "离线"}
                  </span>
                </div>
              ))}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
