import { useState } from "react";
import { CheckCircle2, ChevronRight } from "lucide-react";
import type { ChatMessage, WidgetNode, WidgetPayload } from "../../api/types";

interface WidgetOption {
  label: string;
  value: string;
  primary?: boolean;
}

function extractTitle(widget?: WidgetPayload): string {
  if (!widget) return "需要你确认";
  if (widget.title) return widget.title;
  if (widget.root?.title) return widget.root.title;
  if (widget.root?.text) return widget.root.text;
  const firstText = widget.root?.children?.find((c) => c.text || c.title || c.caption);
  return firstText?.title || firstText?.text || firstText?.caption || "请选择下一步";
}

function collectButtons(node?: WidgetNode, acc: WidgetOption[] = []): WidgetOption[] {
  if (!node) return acc;
  if (node.type?.toLowerCase() === "button") {
    const label = node.label || node.text || node.title || "选择";
    const actionVal =
      typeof node.onClickAction === "string"
        ? node.onClickAction
        : node.onClickAction?.value || node.onClickAction?.label || label;
    acc.push({
      label,
      value: actionVal,
      primary: node.style === "primary",
    });
  }
  if (Array.isArray(node.options)) {
    for (const opt of node.options) {
      if (typeof opt === "string") {
        acc.push({ label: opt, value: opt });
      } else if (opt?.label || opt?.value) {
        acc.push({ label: opt.label || opt.value || "", value: opt.value || opt.label || "" });
      }
    }
  }
  if (Array.isArray(node.children)) {
    for (const child of node.children) {
      collectButtons(child, acc);
    }
  }
  return acc;
}

export function isPendingWidgetMessage(msg: ChatMessage, receipts: Record<string, string>): boolean {
  if (!msg.widget) return false;
  if (msg.widget.settled || msg.widget.resolved || msg.widget.status === "resolved") return false;
  if (receipts[msg.id]) return false;
  return true;
}

export function WidgetPinnedBar({
  pendingWidgets,
  onJump,
}: {
  pendingWidgets: ChatMessage[];
  onJump: (messageId: string) => void;
}) {
  if (pendingWidgets.length === 0) return null;
  const first = pendingWidgets[0];
  const title = extractTitle(first.widget);

  return (
    <button
      type="button"
      onClick={() => onJump(first.id)}
      className="luna-pressable flex min-h-[40px] w-full items-center justify-between gap-2 px-4 py-2 text-left text-[13px]"
      style={{
        background: "var(--luna-accent-soft)",
        color: "var(--luna-accent)",
        borderBottom: "0.5px solid var(--luna-hairline)",
      }}
    >
      <span className="truncate font-medium">
        待确认：{title}
        {pendingWidgets.length > 1 ? `（共 ${pendingWidgets.length} 项）` : ""}
      </span>
      <span className="flex shrink-0 items-center gap-0.5 font-medium">
        去处理
        <ChevronRight className="h-4 w-4" />
      </span>
    </button>
  );
}

export function WidgetCard({
  message,
  receipt,
  highlighted,
  onSelect,
}: {
  message: ChatMessage;
  receipt?: string;
  highlighted?: boolean;
  onSelect: (label: string, payloadText: string) => Promise<void>;
}) {
  const widget = message.widget;
  const [submitting, setSubmitting] = useState(false);
  const [note, setNote] = useState("");

  if (!widget) return null;

  const title = extractTitle(widget);
  const options: WidgetOption[] = [
    ...collectButtons(widget.root),
    ...(Array.isArray(widget.options)
      ? widget.options.map((o) =>
          typeof o === "string"
            ? { label: o, value: o }
            : { label: o.label || o.value || "", value: o.value || o.label || "" },
        )
      : []),
  ];

  const settled = Boolean(receipt || widget.settled || widget.resolved || widget.status === "resolved");

  const handleClick = async (opt: WidgetOption) => {
    if (submitting || settled) return;
    setSubmitting(true);
    const finalText = note.trim() ? `${opt.value}（备注：${note.trim()}）` : opt.value;
    try {
      await onSelect(opt.label, finalText);
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div
      id={`widget-anchor-${message.id}`}
      className="mt-3 rounded-[18px] p-4 transition-shadow"
      style={{
        background: "var(--luna-surface-primary)",
        border: highlighted
          ? "1.5px solid var(--luna-accent)"
          : "0.5px solid var(--luna-border)",
      }}
    >
      <div className="mb-3 flex items-start justify-between gap-2">
        <div className="text-[15px] font-medium" style={{ color: "var(--luna-text-primary)" }}>
          {title}
        </div>
        {settled && (
          <span
            className="flex shrink-0 items-center gap-1 rounded-full px-2.5 py-0.5 text-[12px] font-medium"
            style={{
              background: "color-mix(in srgb, var(--luna-status-online) 14%, transparent)",
              color: "var(--luna-status-online)",
            }}
          >
            <CheckCircle2 className="h-3.5 w-3.5" />
            {receipt ? `已选：${receipt}` : "已处理"}
          </span>
        )}
      </div>

      {!settled && (
        <>
          <div className="flex flex-wrap gap-2">
            {options.length > 0 ? (
              options.map((opt, idx) => (
                <button
                  key={`${opt.label}-${idx}`}
                  type="button"
                  disabled={submitting}
                  onClick={() => void handleClick(opt)}
                  className="luna-pressable min-h-[44px] flex-1 basis-[140px] rounded-[12px] px-4 py-2 text-[14px] font-medium disabled:opacity-50"
                  style={{
                    background:
                      opt.primary || idx === 0
                        ? "var(--luna-accent)"
                        : "var(--luna-surface-elevated)",
                    color: opt.primary || idx === 0 ? "#FFFFFF" : "var(--luna-text-primary)",
                  }}
                >
                  {opt.label}
                </button>
              ))
            ) : (
              <button
                type="button"
                disabled={submitting}
                onClick={() => void handleClick({ label: "按推荐执行", value: "按推荐执行" })}
                className="luna-pressable min-h-[44px] rounded-[12px] px-4 py-2 text-[14px] font-medium text-white disabled:opacity-50"
                style={{ background: "var(--luna-accent)" }}
              >
                按推荐执行
              </button>
            )}
          </div>

          <input
            type="text"
            value={note}
            onChange={(e) => setNote(e.target.value)}
            placeholder="可选：补充一句备注"
            className="mt-2.5 min-h-[40px] w-full rounded-[12px] px-3 text-[13px] outline-none"
            style={{
              background: "var(--luna-bg)",
              color: "var(--luna-text-primary)",
              border: "0.5px solid var(--luna-hairline)",
            }}
          />
        </>
      )}
    </div>
  );
}
