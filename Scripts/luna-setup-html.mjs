export const PAIRING_TTL_MS = 300_000; // 5 分钟一次即焚

// MARK: - 内存态高清二维码临时微页（Apple Pro Titanium 暗色规范，零落盘）

export function buildMicroPageHTML({
  hostName,
  safetyCode,
  initialSvg,
  expiresAtMs,
  channelSummary,
  modelNotice = '',
}) {
  const safeHost = String(hostName || '这台电脑').replace(/[<>&"]/g, '');
  const safeCode = String(safetyCode || '').replace(/[<>&"]/g, '');
  const safeSummary = String(channelSummary || '同 Wi-Fi 毫秒级直连').replace(/[<>&"]/g, '');
  const safeNotice = String(modelNotice || '').replace(/[<>&"]/g, '');
  return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Luna Agent · 手机扫码直连</title>
<style>
  :root {
    color-scheme: dark;
    --bg: #0B0B0C;
    --card: #161617;
    --border: rgba(255,255,255,0.09);
    --text: #F5F5F7;
    --muted: #86868B;
    --blue: #2997FF;
    --green: #30D158;
    --amber: #FF9F0A;
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    min-height: 100vh;
    background: radial-gradient(circle at 50% 0%, #1A1D24 0%, var(--bg) 62%);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 24px;
    -webkit-font-smoothing: antialiased;
  }
  .card {
    width: 100%;
    max-width: 420px;
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 28px;
    padding: 32px 28px 26px;
    text-align: center;
    box-shadow: 0 24px 64px rgba(0,0,0,0.55);
  }
  .badge {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    padding: 6px 14px;
    border-radius: 999px;
    background: rgba(41,151,255,0.12);
    color: var(--blue);
    font-size: 13px;
    font-weight: 600;
    margin-bottom: 16px;
  }
  h1 {
    font-size: 24px;
    font-weight: 600;
    letter-spacing: -0.02em;
    margin-bottom: 8px;
  }
  .subtitle {
    font-size: 14px;
    color: var(--muted);
    line-height: 1.5;
    margin-bottom: 24px;
  }
  .qr-shell {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    padding: 16px;
    border-radius: 22px;
    background: #FFFFFF;
    box-shadow: 0 12px 32px rgba(0,0,0,0.35);
    transition: transform 0.34s cubic-bezier(0.22, 1, 0.36, 1), opacity 0.28s ease;
  }
  .qr-shell svg { display: block; width: 248px; height: 248px; }
  .status-row {
    margin-top: 20px;
    display: inline-flex;
    align-items: center;
    gap: 8px;
    font-size: 14px;
    font-weight: 500;
    color: var(--text);
  }
  .dot {
    width: 9px;
    height: 9px;
    border-radius: 50%;
    background: var(--green);
    box-shadow: 0 0 10px var(--green);
    animation: pulse 1.8s ease-in-out infinite;
  }
  @keyframes pulse {
    0%, 100% { opacity: 1; transform: scale(1); }
    50% { opacity: 0.45; transform: scale(0.82); }
  }
  .progress-wrap {
    margin: 14px auto 0;
    width: 248px;
    height: 4px;
    border-radius: 999px;
    background: rgba(255,255,255,0.08);
    overflow: hidden;
  }
  .progress-bar {
    height: 100%;
    width: 100%;
    background: var(--blue);
    transition: width 0.8s linear;
  }
  .meta {
    margin-top: 14px;
    font-size: 13px;
    color: var(--muted);
    line-height: 1.6;
  }
  .meta strong { color: var(--text); font-weight: 600; }
  .actions {
    margin-top: 20px;
    display: flex;
    justify-content: center;
    gap: 10px;
  }
  button {
    appearance: none;
    border: 0;
    border-radius: 12px;
    padding: 10px 18px;
    font-size: 14px;
    font-weight: 500;
    cursor: pointer;
    background: #2C2C2E;
    color: var(--text);
    transition: background 0.18s ease, transform 0.12s ease;
  }
  button:hover { background: #3A3A3C; }
  button:active { transform: scale(0.97); }
  .success-panel {
    display: none;
    padding: 28px 12px 12px;
  }
  .check-circle {
    width: 72px;
    height: 72px;
    margin: 0 auto 18px;
    border-radius: 50%;
    background: rgba(48,209,88,0.16);
    color: var(--green);
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 36px;
    font-weight: 700;
  }
  .paired .qr-section { display: none; }
  .paired .success-panel { display: block; }
</style>
</head>
<body>
  <main class="card" id="card">
    <div class="badge">Luna Agent · ${safeHost}</div>
    <section class="qr-section">
      <h1>手机扫一扫，3 秒直连</h1>
      <p class="subtitle">打开手机上的 Luna 对准下方二维码，自动校验连通并进入聊天</p>
      <div class="qr-shell" id="qrBox">${initialSvg}</div>
      <div class="status-row">
        <span class="dot" id="statusDot"></span>
        <span id="statusText">等待手机扫码直连…</span>
      </div>
      <div class="progress-wrap"><div class="progress-bar" id="progressBar"></div></div>
      <div class="meta">
        <div>安全码：<strong id="safetyCode">${safeCode}</strong> · <span id="countdown">05:00</span> 后自动换新码</div>
        <div>${safeSummary}</div>
        ${safeNotice ? `<div style="margin-top:8px;color:var(--amber);">${safeNotice}</div>` : ''}
      </div>
      <div class="actions">
        <button id="refreshBtn" type="button">刷新二维码</button>
      </div>
    </section>
    <section class="success-panel">
      <div class="check-circle">✓</div>
      <h1 id="pairedTitle">手机已直连！</h1>
      <p class="subtitle" id="pairedSub">连接已加密保存，现在就可以在手机上开始聊天。本窗口稍后自动关闭。</p>
    </section>
  </main>
<script>
(() => {
  let expiresAt = ${Number(expiresAtMs) || Date.now() + PAIRING_TTL_MS};
  const ttlMs = ${PAIRING_TTL_MS};
  let refreshing = false;
  let paired = false;

  const card = document.getElementById('card');
  const qrBox = document.getElementById('qrBox');
  const statusText = document.getElementById('statusText');
  const safetyCodeEl = document.getElementById('safetyCode');
  const countdownEl = document.getElementById('countdown');
  const progressBar = document.getElementById('progressBar');
  const refreshBtn = document.getElementById('refreshBtn');
  const pairedTitle = document.getElementById('pairedTitle');

  function formatRemain(ms) {
    const s = Math.max(0, Math.ceil(ms / 1000));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return String(m).padStart(2, '0') + ':' + String(r).padStart(2, '0');
  }

  async function refreshCode() {
    if (refreshing || paired) return;
    refreshing = true;
    statusText.textContent = '正在为你更新安全二维码…';
    try {
      const res = await fetch('/api/refresh', { method: 'POST' });
      if (res.ok) {
        const data = await res.json();
        qrBox.innerHTML = data.svg;
        safetyCodeEl.textContent = data.safetyCode;
        expiresAt = data.expiresAtMs;
        statusText.textContent = '等待手机扫码直连…';
      }
    } catch (_) {
      statusText.textContent = '刷新遇到小波动，稍后再试…';
    } finally {
      refreshing = false;
    }
  }

  refreshBtn.addEventListener('click', refreshCode);

  async function tick() {
    if (paired) return;
    const remain = expiresAt - Date.now();
    countdownEl.textContent = formatRemain(remain);
    const pct = Math.max(0, Math.min(100, (remain / ttlMs) * 100));
    progressBar.style.width = pct.toFixed(1) + '%';
    if (remain <= 15000 && !refreshing) {
      await refreshCode();
      return;
    }
    try {
      const res = await fetch('/api/status');
      if (res.ok) {
        const data = await res.json();
        if (data.paired) {
          paired = true;
          card.classList.add('paired');
          if (data.deviceLabel) {
            pairedTitle.textContent = '已连上 ' + data.deviceLabel + '！';
          }
          clearInterval(timer);
          setTimeout(() => { try { window.close(); } catch (_) {} }, 3500);
        }
      }
    } catch (_) {}
  }

  const timer = setInterval(tick, 1000);
  tick();
})();
</script>
</body>
</html>`;
}
