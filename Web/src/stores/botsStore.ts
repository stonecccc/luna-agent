import { create } from "zustand";
import { lunaApi, LunaApiError } from "../api/client";
import type { BotSummary } from "../api/types";

interface BotsState {
  bots: BotSummary[];
  selectedBotId: string | null;
  loading: boolean;
  error: string | null;
  loadBots: (opts?: { silent?: boolean }) => Promise<void>;
  selectBot: (botId: string) => void;
  setBotBusy: (botId: string, busy: boolean, activity?: string) => void;
  reset: () => void;
}

function sortBots(bots: BotSummary[]): BotSummary[] {
  return [...bots].sort((a, b) => {
    const aPrimary = a.isPrimary || a.isChief ? 1 : 0;
    const bPrimary = b.isPrimary || b.isChief ? 1 : 0;
    if (aPrimary !== bPrimary) return bPrimary - aPrimary;
    const aBusy = a.busy ? 1 : 0;
    const bBusy = b.busy ? 1 : 0;
    if (aBusy !== bBusy) return bBusy - aBusy;
    return (a.name || "").localeCompare(b.name || "", "zh-CN");
  });
}

export const useBotsStore = create<BotsState>((set, get) => ({
  bots: [],
  selectedBotId: null,
  loading: false,
  error: null,

  async loadBots(opts) {
    if (!opts?.silent) set({ loading: true, error: null });
    try {
      const payload = await lunaApi.getBots();
      const sorted = sortBots(Array.isArray(payload.bots) ? payload.bots : []);
      const currentSelected = get().selectedBotId;
      const stillExists = currentSelected && sorted.some((b) => b.id === currentSelected);
      const nextSelected = stillExists ? currentSelected : (sorted[0]?.id ?? null);
      set({
        bots: sorted,
        selectedBotId: nextSelected,
        loading: false,
        error: null,
      });
    } catch (err) {
      if (err instanceof LunaApiError && err.isAuthError) {
        set({ bots: [], selectedBotId: null, loading: false, error: err.message });
        return;
      }
      const msg = err instanceof LunaApiError ? err.message : "没能获取助手列表，点这里重试。";
      set({ loading: false, error: msg });
    }
  },

  selectBot(botId) {
    set({ selectedBotId: botId });
  },

  setBotBusy(botId, busy, activity) {
    set((state) => ({
      bots: state.bots.map((b) =>
        b.id === botId ? { ...b, busy, ...(activity !== undefined ? { activity } : {}) } : b,
      ),
    }));
  },

  reset() {
    set({ bots: [], selectedBotId: null, loading: false, error: null });
  },
}));
