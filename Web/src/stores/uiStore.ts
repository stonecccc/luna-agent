import { create } from "zustand";
import type { AttachmentItem, MainTab } from "../api/types";

export type ThemePreference = "system" | "dark" | "light";

interface UiState {
  activeTab: MainTab;
  theme: ThemePreference;
  fontScale: number;
  enterToSend: boolean;
  inspectorOpen: boolean;
  ipadSidebarOpen: boolean;
  settingsOpen: boolean;
  commandOpen: boolean;
  previewAttachment: AttachmentItem | null;
  highlightedWidgetId: string | null;

  setActiveTab: (tab: MainTab) => void;
  setTheme: (theme: ThemePreference) => void;
  adjustFontScale: (delta: number) => void;
  resetFontScale: () => void;
  setEnterToSend: (v: boolean) => void;
  toggleInspector: () => void;
  setInspectorOpen: (v: boolean) => void;
  toggleIpadSidebar: () => void;
  setSettingsOpen: (v: boolean) => void;
  setCommandOpen: (v: boolean) => void;
  setPreviewAttachment: (item: AttachmentItem | null) => void;
  highlightWidget: (id: string | null) => void;
}

function applyThemeToDom(theme: ThemePreference) {
  if (typeof document === "undefined") return;
  const root = document.documentElement;
  if (theme === "system") {
    root.removeAttribute("data-theme");
  } else {
    root.setAttribute("data-theme", theme);
  }
}

function applyFontScaleToDom(scale: number) {
  if (typeof document === "undefined") return;
  document.documentElement.style.setProperty("--luna-font-scale", String(scale));
}

export const useUiStore = create<UiState>((set, get) => ({
  activeTab: "chat",
  theme: "system",
  fontScale: 1,
  enterToSend: true,
  inspectorOpen: false,
  ipadSidebarOpen: true,
  settingsOpen: false,
  commandOpen: false,
  previewAttachment: null,
  highlightedWidgetId: null,

  setActiveTab(activeTab) {
    set({ activeTab });
  },

  setTheme(theme) {
    applyThemeToDom(theme);
    set({ theme });
  },

  adjustFontScale(delta) {
    const next = Math.min(1.25, Math.max(0.9, Number((get().fontScale + delta).toFixed(2))));
    applyFontScaleToDom(next);
    set({ fontScale: next });
  },

  resetFontScale() {
    applyFontScaleToDom(1);
    set({ fontScale: 1 });
  },

  setEnterToSend(enterToSend) {
    set({ enterToSend });
  },

  toggleInspector() {
    set((s) => ({ inspectorOpen: !s.inspectorOpen }));
  },

  setInspectorOpen(inspectorOpen) {
    set({ inspectorOpen });
  },

  toggleIpadSidebar() {
    set((s) => ({ ipadSidebarOpen: !s.ipadSidebarOpen }));
  },

  setSettingsOpen(settingsOpen) {
    set({ settingsOpen });
  },

  setCommandOpen(commandOpen) {
    set({ commandOpen });
  },

  setPreviewAttachment(previewAttachment) {
    set({ previewAttachment });
  },

  highlightWidget(highlightedWidgetId) {
    set({ highlightedWidgetId });
  },
}));
