import { useEffect } from "react";
import { createLunaSseClient } from "./api/sse";
import { LoginView } from "./features/auth/LoginView";
import { AttachmentLightbox } from "./features/chat/AttachmentLightbox";
import { CommandPalette } from "./features/command/CommandPalette";
import { SettingsModal } from "./features/settings/SettingsModal";
import { useViewportTier } from "./hooks/useViewportTier";
import { IOSShell } from "./layouts/IOSShell";
import { IPadShell } from "./layouts/IPadShell";
import { MacShell } from "./layouts/MacShell";
import { useAuthStore } from "./stores/authStore";
import { useBotsStore } from "./stores/botsStore";
import { useThreadsStore } from "./stores/threadsStore";
import { useUiStore } from "./stores/uiStore";

export function App() {
  const tier = useViewportTier();
  const checked = useAuthStore((s) => s.checked);
  const authenticated = useAuthStore((s) => s.authenticated);
  const checkStatus = useAuthStore((s) => s.checkStatus);
  const clearSessionLocally = useAuthStore((s) => s.clearSessionLocally);

  const loadBots = useBotsStore((s) => s.loadBots);
  const resetBots = useBotsStore((s) => s.reset);
  const setBotBusy = useBotsStore((s) => s.setBotBusy);

  const applySseEvent = useThreadsStore((s) => s.applySseEvent);
  const setConnectionState = useThreadsStore((s) => s.setConnectionState);
  const resetThreads = useThreadsStore((s) => s.reset);

  const previewAttachment = useUiStore((s) => s.previewAttachment);
  const setPreviewAttachment = useUiStore((s) => s.setPreviewAttachment);
  const setActiveTab = useUiStore((s) => s.setActiveTab);
  const toggleInspector = useUiStore((s) => s.toggleInspector);
  const setCommandOpen = useUiStore((s) => s.setCommandOpen);
  const setSettingsOpen = useUiStore((s) => s.setSettingsOpen);
  const adjustFontScale = useUiStore((s) => s.adjustFontScale);
  const resetFontScale = useUiStore((s) => s.resetFontScale);

  // 1. Check auth status on boot
  useEffect(() => {
    void checkStatus();
  }, [checkStatus]);

  // 2. When authenticated, load bots and open zero-buffer SSE stream
  useEffect(() => {
    if (!authenticated) {
      resetBots();
      resetThreads();
      return;
    }

    void loadBots();

    const sse = createLunaSseClient({
      onStateChange: (st) => setConnectionState(st),
      onAuthExpired: () => clearSessionLocally(),
      onReconnectSync: () => {
        void loadBots({ silent: true });
      },
      onEvent: (env) => {
        applySseEvent(env);
        if (env.kind === "runtime" && env.botId && env.event?.type) {
          if (env.event.type === "turn.started") {
            setBotBusy(String(env.botId), true);
          } else if (env.event.type === "turn.completed" || env.event.type === "runtime.error") {
            setBotBusy(String(env.botId), false);
          }
        }
      },
    });

    return () => {
      sse.close();
    };
  }, [authenticated, loadBots, resetBots, resetThreads, applySseEvent, setConnectionState, setBotBusy, clearSessionLocally]);

  // 3. Desktop & external keyboard shortcuts (⌘K, ⌘\, ⌘,, ⌘1/2/3, ⌘+/⌘-/⌘0)
  useEffect(() => {
    if (!authenticated) return;
    const onKeyDown = (e: KeyboardEvent) => {
      const mod = e.metaKey || e.ctrlKey;
      if (!mod) return;
      const key = e.key.toLowerCase();
      if (key === "k") {
        e.preventDefault();
        setCommandOpen(true);
      } else if (key === "\\") {
        e.preventDefault();
        toggleInspector();
      } else if (key === ",") {
        e.preventDefault();
        setSettingsOpen(true);
      } else if (key === "1") {
        e.preventDefault();
        setActiveTab(tier === "ipad" ? "workbench" : "chat");
      } else if (key === "2") {
        e.preventDefault();
        setActiveTab(tier === "ipad" ? "chat" : "board");
      } else if (key === "3") {
        e.preventDefault();
        setActiveTab(tier === "ipad" ? "board" : "workbench");
      } else if (tier === "mac" && (key === "=" || key === "+")) {
        e.preventDefault();
        adjustFontScale(0.05);
      } else if (tier === "mac" && key === "-") {
        e.preventDefault();
        adjustFontScale(-0.05);
      } else if (tier === "mac" && key === "0") {
        e.preventDefault();
        resetFontScale();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [
    authenticated,
    tier,
    setActiveTab,
    toggleInspector,
    setCommandOpen,
    setSettingsOpen,
    adjustFontScale,
    resetFontScale,
  ]);

  if (!checked) {
    return (
      <div
        className="flex h-full w-full items-center justify-center text-[14px]"
        style={{ background: "var(--luna-bg)", color: "var(--luna-text-secondary)" }}
      >
        正在连接电脑…
      </div>
    );
  }

  if (!authenticated) {
    return <LoginView />;
  }

  return (
    <>
      {tier === "mac" && <MacShell />}
      {tier === "ipad" && <IPadShell />}
      {tier === "ios" && <IOSShell />}
      <SettingsModal tier={tier} />
      <CommandPalette />
      <AttachmentLightbox item={previewAttachment} onClose={() => setPreviewAttachment(null)} />
    </>
  );
}
