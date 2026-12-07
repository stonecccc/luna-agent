import WebSocket from 'ws';

const ROOM = /^[a-f0-9]{64}$/;

export function parseJoin(data, isBinary) {
  if (isBinary || data.length > 512) return null;
  let join;
  try { join = JSON.parse(data.toString('utf8')); } catch { return null; }
  if (join === null || typeof join !== 'object' || Object.keys(join).length !== 3 ||
      join.type !== 'join' || typeof join.room !== 'string' || join.room.length !== 64 ||
      !ROOM.test(join.room) || (join.role !== 'mac' && join.role !== 'phone')) return null;
  return { room: join.room, role: join.role };
}

// Queue nothing at application level. Budget for a maximum-size unmasked WS header too.
export function sendBounded(ws, data, binary, maxBytes) {
  if (ws.readyState !== WebSocket.OPEN) return false;
  if (ws.bufferedAmount + Buffer.byteLength(data) + 10 > maxBytes) {
    ws.terminate();
    return false;
  }
  ws.send(data, { binary, compress: false }, (err) => { if (err) ws.terminate(); });
  return true;
}

// A server heartbeat solicits exactly one empty pong per interval.
export function receivePong(client, n, charge) {
  if (!client.alive && n === 0) { client.alive = true; return true; }
  return charge(n);
}
