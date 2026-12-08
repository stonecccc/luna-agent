export type ViewportTier = "mac" | "ipad" | "ios";

export type MainTab = "chat" | "board" | "workbench";

export interface AuthStatusResponse {
  authenticated: boolean;
  authMode: "feishu" | "token";
  hasFeishuAuth: boolean;
  webEnabled: boolean;
}

export interface BotSummary {
  id: string;
  name: string;
  title?: string;
  role?: string;
  description?: string;
  section?: string;
  department?: string;
  color?: string;
  avatarUrl?: string;
  busy?: boolean;
  activity?: string;
  unread?: number | boolean;
  mainThreadId?: string;
  threadId?: string;
  activeLeafId?: string;
  modelSelection?: {
    provider?: string;
    model?: string;
    label?: string;
  } | string;
  isPrimary?: boolean;
  isChief?: boolean;
  tasks?: Array<{
    id?: string;
    threadId?: string;
    title?: string;
    status?: string;
    busy?: boolean;
    updatedAt?: number;
  }>;
}

export interface BotsPayload {
  bots: BotSummary[];
  sections?: Array<{ id?: string; name?: string; title?: string }>;
  compact?: boolean;
}

export interface AttachmentItem {
  id?: string;
  key?: string;
  name?: string;
  filename?: string;
  mimeType?: string;
  contentType?: string;
  size?: number;
  url?: string;
  path?: string;
  thumbUrl?: string;
  width?: number;
  height?: number;
}

export interface WidgetAction {
  type?: string;
  label?: string;
  value?: string;
  payload?: Record<string, unknown>;
}

export interface WidgetNode {
  type?: string;
  title?: string;
  text?: string;
  label?: string;
  caption?: string;
  style?: string;
  name?: string;
  id?: string;
  value?: string;
  defaultValue?: string;
  placeholder?: string;
  options?: Array<string | { label?: string; value?: string; description?: string }>;
  onClickAction?: WidgetAction | string;
  children?: WidgetNode[];
}

export interface WidgetPayload {
  id?: string;
  widgetId?: string;
  rev?: number;
  status?: string;
  settled?: boolean;
  resolved?: boolean;
  root?: WidgetNode;
  title?: string;
  prompt?: string;
  options?: Array<string | { label?: string; value?: string }>;
}

export interface ChatMessage {
  id: string;
  at?: number;
  parentId?: string | null;
  role: "user" | "bot" | "assistant" | "system" | string;
  kind?: string;
  text?: string;
  thinking?: string;
  attachments?: AttachmentItem[];
  files?: AttachmentItem[];
  widget?: WidgetPayload;
  tool?: { name?: string; status?: string };
  pending?: boolean;
  failed?: boolean;
  streaming?: boolean;
}

export interface ThreadMessagesResponse {
  messages: ChatMessage[];
  hasMore?: boolean;
  activeLeafId?: string;
}

export interface ThreadSummary {
  id: string;
  title?: string;
  updatedAt?: number;
  busy?: boolean;
  isMain?: boolean;
}

export interface BoardSnapshot {
  cards?: Array<{
    id: string;
    title?: string;
    status?: string;
    botName?: string;
    botId?: string;
    summary?: string;
    updatedAt?: number;
  }>;
  threads?: Array<{
    id: string;
    title?: string;
    status?: string;
    botName?: string;
    botId?: string;
    resultSummary?: string;
    updatedAt?: number;
  }>;
}

export interface WorkbenchSnapshot {
  onlineDevices?: number;
  devices?: Array<{ id?: string; name?: string; online?: boolean; platform?: string }>;
  summary?: Record<string, unknown>;
  notifications?: Array<{ id?: string; title?: string; body?: string; at?: number }>;
}
