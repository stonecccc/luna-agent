import type { AttachmentItem } from "../../api/types";

export function sanitizeAttachmentUrl(raw?: string | null): string {
  const trimmed = (raw || "").trim();
  if (!trimmed || /[\u0000-\u001F\u007F]/.test(trimmed)) return "";
  if (trimmed.startsWith("/")) {
    if (trimmed.startsWith("//") || trimmed.startsWith("/\\")) return "";
    return trimmed;
  }
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol === "http:" || parsed.protocol === "https:") {
      return trimmed;
    }
  } catch (err) {
    console.debug("[luna-web] blocked invalid attachment url", err);
  }
  return "";
}

export function resolveAttachmentUrl(item: AttachmentItem, thumb = false): string {
  if (thumb && item.thumbUrl) {
    return sanitizeAttachmentUrl(item.thumbUrl);
  }
  if (item.url) {
    const safeUrl = sanitizeAttachmentUrl(item.url);
    if (!safeUrl) return "";
    if (thumb && safeUrl.startsWith("/api/attachments/") && !safeUrl.includes("thumb=")) {
      return `${safeUrl}${safeUrl.includes("?") ? "&" : "?"}thumb=1`;
    }
    return safeUrl;
  }
  const key = item.key || item.id || "";
  if (key) {
    return `/api/attachments/${encodeURIComponent(key)}${thumb ? "?thumb=1" : ""}`;
  }
  return "";
}
