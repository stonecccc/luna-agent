import { useEffect, useState } from "react";
import type { ViewportTier } from "../api/types";

function computeTier(): ViewportTier {
  if (typeof window === "undefined") return "mac";
  const width = window.innerWidth;
  if (width < 768) return "ios";
  const isCoarsePointer =
    window.matchMedia?.("(pointer: coarse)").matches ||
    window.matchMedia?.("(hover: none)").matches;
  if (width >= 1024 && !isCoarsePointer) return "mac";
  return "ipad";
}

export function useViewportTier(): ViewportTier {
  const [tier, setTier] = useState<ViewportTier>(computeTier);

  useEffect(() => {
    const update = () => setTier(computeTier());
    const mqCoarse = window.matchMedia("(pointer: coarse)");
    const mqHover = window.matchMedia("(hover: none)");
    window.addEventListener("resize", update);
    mqCoarse.addEventListener?.("change", update);
    mqHover.addEventListener?.("change", update);
    return () => {
      window.removeEventListener("resize", update);
      mqCoarse.removeEventListener?.("change", update);
      mqHover.removeEventListener?.("change", update);
    };
  }, []);

  return tier;
}

/** 监听移动端软键盘弹起（visualViewport 缩小时自动隐藏底部 3-Tab 栏） */
export function useKeyboardVisible(): boolean {
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    const vv = window.visualViewport;
    if (!vv) return;
    const check = () => {
      const heightDiff = window.innerHeight - vv.height;
      setVisible(heightDiff > 140);
    };
    vv.addEventListener("resize", check);
    return () => vv.removeEventListener("resize", check);
  }, []);

  return visible;
}
