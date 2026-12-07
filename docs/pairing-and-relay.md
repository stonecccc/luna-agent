# Device Pairing & Self-Hosted Relay Guide / 设备配对与自托管中继指南

Luna Agent uses a lightweight, stateless self-hosted WebSocket relay (`Relay/`) to bridge macOS and iOS devices across networks. Connections are protected by **true end-to-end encryption (E2EE: Apple CryptoKit X25519 + HKDF-SHA256 + AES-256-GCM with QR-pinned identity & perfect forward secrecy, zero-knowledge blind relay forwarding)** layered over **TLS/HTTPS/WSS (or Tailscale) transport encryption** and **local Apple Keychain authentication**.

Luna Agent 通过轻量级无状态自托管 WebSocket 中继服务（`Relay/`）连接 Mac 与 iOS 设备。通信安全采用 **真实端到端加密（E2EE：Apple 原生 CryptoKit X25519 + HKDF-SHA256 + AES-256-GCM，配对钉死 + 前向保密，Relay 零知盲转发）+ TLS/HTTPS/WSS（或 Tailscale）传输加密 + 本地 Keychain 鉴权**。

---

## Security Model / 安全模型

- **Application-layer E2EE (zero-knowledge blind relay)**: Devices pin each other's long-term X25519 public key via pairing QR code (displaying a verification safety code) and negotiate ephemeral X25519 session keys with HKDF-SHA256 + AES-256-GCM per connection (PFS). The relay only forwards opaque ciphertext frames and cannot decrypt payloads.
- **Zero accounts & zero storage**: The relay requires no user accounts, database, disk queues, or message logs.
- **Strict room forwarding**: Clients cannot specify target hosts, ports, or arbitrary URLs; the relay never initiates outbound TCP/SOCKS tunnels.
- **Metadata visibility**: The relay only observes room IDs (64-char lowercase hex), roles (`mac` / `phone`), source IP, payload size, and timestamps. Treat pairing as transport setup, not identity proof.

---

## Local Run & Verification / 本地启动与测试

Requires **Node.js 22+**:

```bash
cd Relay
npm ci --ignore-scripts
npm test
npm start
```

- Default listen address: `127.0.0.1:18106` (override via `PI_LINK_PORT`).
- Local WebSocket endpoint: `ws://127.0.0.1:18106/pi-link/v1`.
- Health check: `GET /pi-link/health` → `{"product":"pi-link-relay","version":"1.0.0","protocol":1}`.

---

## Protocol v1 Summary / 协议要点

1. Connect to exact path `/pi-link/v1` (no query string) and send a JSON join frame:
   ```json
   {"type":"join","room":"<64-hex-chars>","role":"mac"}
   ```
   Valid roles are `mac` and `phone`.
2. On join, the client receives `{"type":"ready"}`. When both roles are present, both receive `{"type":"peer"}`.
3. After joining, only binary frames are accepted and forwarded verbatim to the peer.
4. When a peer disconnects, the remaining side receives `{"type":"left"}` and waits for a fresh handshake.

### Built-in Limits / 默认安全限额

| Dimension | Default Limit |
|---|---|
| Capacity | 64 WebSockets total, 32 rooms, 8 connections per IP |
| Timeouts | 5s to join; 120s idle wait without peer (close `1008`) |
| Heartbeat | Ping every 30s; missing pong terminates connection |
| Message size | Max 512 B join text; max 512 KiB binary message (close `1009`), compression disabled |
| Slow receiver | Disconnects receiver if queued bytes exceed 1 MiB |
| Rate budgets | Overridable via `PI_LINK_BUDGETS` JSON env var |

---

## Production Reverse Proxy Notes / 生产反代要点

- Run **a single Relay process** per endpoint (rooms live in-memory; do not load-balance across multiple workers).
- Terminate TLS at your reverse proxy (Caddy / Nginx / Cloudflare Tunnel) and forward to `127.0.0.1:18106`.
- When running behind a trusted local reverse proxy, set `PI_LINK_PROXY_MODE=1` and overwrite `X-Real-IP` with the verified client IP.
- Sample systemd unit and Nginx snippets are available in [`Relay/deploy/`](../Relay/deploy/) and detailed operational notes in [`Relay/README.md`](../Relay/README.md).
