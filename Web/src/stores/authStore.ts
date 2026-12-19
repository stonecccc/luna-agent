import { create } from "zustand";
import { lunaApi, LunaApiError, registerAuthFailureListener } from "../api/client";
import type { AuthStatusResponse } from "../api/types";

interface AuthState {
  checked: boolean;
  authenticated: boolean;
  authMode: "feishu" | "token";
  hasFeishuAuth: boolean;
  loading: boolean;
  error: string | null;
  checkStatus: () => Promise<void>;
  pairWithCode: (code: string) => Promise<boolean>;
  pairWithAppToken: (appToken: string) => Promise<boolean>;
  logout: () => Promise<void>;
  clearSessionLocally: () => void;
  clearError: () => void;
}

export const useAuthStore = create<AuthState>((set) => {
  registerAuthFailureListener(() => {
    set({
      authenticated: false,
      checked: true,
      error: "登录已失效，请重新连接主控电脑。",
    });
  });

  return {
    checked: false,
    authenticated: false,
    authMode: "token",
    hasFeishuAuth: false,
    loading: false,
    error: null,

    async checkStatus() {
      set({ loading: true, error: null });
      try {
        const res: AuthStatusResponse = await lunaApi.getAuthStatus();
        set({
          checked: true,
          authenticated: Boolean(res.authenticated),
          authMode: res.authMode || "token",
          hasFeishuAuth: Boolean(res.hasFeishuAuth),
          loading: false,
        });
      } catch (err) {
        const msg = err instanceof LunaApiError ? err.message : "暂时没连上主控电脑，请点这里重试。";
        set({ checked: true, authenticated: false, loading: false, error: msg });
      }
    },

    async pairWithCode(code: string) {
      const trimmed = code.trim();
      if (!trimmed) {
        set({ error: "请先输入配对码。" });
        return false;
      }
      set({ loading: true, error: null });
      try {
        await lunaApi.pairWithCode(trimmed);
        set({ authenticated: true, checked: true, loading: false, error: null });
        return true;
      } catch (err) {
        const msg = err instanceof LunaApiError ? err.message : "配对码无效或已过期，请核对后再试。";
        set({ loading: false, error: msg });
        return false;
      }
    },

    async pairWithAppToken(appToken: string) {
      const trimmed = appToken.trim();
      if (!trimmed) {
        set({ error: "请先粘贴连接密钥。" });
        return false;
      }
      set({ loading: true, error: null });
      try {
        await lunaApi.pairWithAppToken(trimmed);
        set({ authenticated: true, checked: true, loading: false, error: null });
        return true;
      } catch (err) {
        const msg = err instanceof LunaApiError ? err.message : "连接密钥不正确，请核对后再试。";
        set({ loading: false, error: msg });
        return false;
      }
    },

    async logout() {
      set({ loading: true });
      try {
        await lunaApi.logout();
      } catch (err) {
        console.warn("[luna-web] logout request failed, clearing local session", err);
      }
      set({ authenticated: false, loading: false, error: null });
    },

    clearSessionLocally() {
      set({ authenticated: false, checked: true });
    },

    clearError() {
      set({ error: null });
    },
  };
});
