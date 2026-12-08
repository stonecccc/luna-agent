import { Download, FileText, X } from "lucide-react";
import type { AttachmentItem } from "../../api/types";

export function isImageAttachment(item: AttachmentItem): boolean {
  const mime = (item.mimeType || item.contentType || "").toLowerCase();
  if (mime.startsWith("image/")) return true;
  const name = (item.name || item.filename || item.url || "").toLowerCase();
  return /\.(png|jpe?g|gif|webp|avif|svg)(\?|$)/.test(name);
}

export function resolveAttachmentUrl(item: AttachmentItem, thumb = false): string {
  if (thumb && item.thumbUrl) return item.thumbUrl;
  if (item.url) {
    if (thumb && item.url.startsWith("/api/attachments/") && !item.url.includes("thumb=")) {
      return `${item.url}${item.url.includes("?") ? "&" : "?"}thumb=1`;
    }
    return item.url;
  }
  const key = item.key || item.id || "";
  if (key) {
    return `/api/attachments/${encodeURIComponent(key)}${thumb ? "?thumb=1" : ""}`;
  }
  return "";
}

export function AttachmentLightbox({
  item,
  onClose,
}: {
  item: AttachmentItem | null;
  onClose: () => void;
}) {
  if (!item) return null;
  const fullUrl = resolveAttachmentUrl(item, false);
  const name = item.name || item.filename || "附件预览";
  const isImg = isImageAttachment(item);

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center p-4"
      style={{ background: "rgba(0, 0, 0, 0.82)" }}
      onClick={onClose}
    >
      <div
        className="relative flex max-h-[90vh] max-w-[92vw] flex-col overflow-hidden rounded-[22px]"
        style={{
          background: "var(--luna-surface-primary)",
          border: "0.5px solid var(--luna-border)",
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <div
          className="flex items-center justify-between gap-4 px-4 py-3"
          style={{ borderBottom: "0.5px solid var(--luna-hairline)" }}
        >
          <span className="truncate text-[14px] font-medium" style={{ color: "var(--luna-text-primary)" }}>
            {name}
          </span>
          <div className="flex items-center gap-2">
            {fullUrl && (
              <a
                href={fullUrl}
                download={name}
                className="luna-pressable flex h-9 items-center gap-1.5 rounded-[10px] px-3 text-[13px] font-medium no-underline"
                style={{
                  background: "var(--luna-surface-elevated)",
                  color: "var(--luna-text-primary)",
                }}
              >
                <Download className="h-4 w-4" />
                <span>下载</span>
              </a>
            )}
            <button
              type="button"
              onClick={onClose}
              aria-label="关闭预览"
              className="luna-pressable flex h-9 w-9 items-center justify-center rounded-[10px]"
              style={{
                background: "var(--luna-surface-elevated)",
                color: "var(--luna-text-primary)",
              }}
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        <div className="flex flex-1 items-center justify-center overflow-auto p-4">
          {isImg && fullUrl ? (
            <img
              src={fullUrl}
              alt={name}
              className="max-h-[75vh] max-w-full rounded-[14px] object-contain"
            />
          ) : (
            <div className="flex flex-col items-center gap-3 px-8 py-12 text-center">
              <FileText className="h-12 w-12" style={{ color: "var(--luna-accent)" }} />
              <div className="text-[15px] font-medium" style={{ color: "var(--luna-text-primary)" }}>
                {name}
              </div>
              {fullUrl && (
                <a
                  href={fullUrl}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="luna-pressable mt-2 inline-flex min-h-[44px] items-center gap-2 rounded-[12px] px-5 text-[14px] font-medium text-white no-underline"
                  style={{ background: "var(--luna-accent)" }}
                >
                  打开文件
                </a>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
