import { test as nodeTest } from 'node:test';
import assert from 'node:assert/strict';
import { once, on } from 'node:events';
import {
  createCipheriv,
  createDecipheriv,
  createHash,
  createHmac,
  createPrivateKey,
  createPublicKey,
  diffieHellman,
  hkdfSync,
  randomBytes,
} from 'node:crypto';
import WebSocket from 'ws';
import { createRelay } from '../src/server.mjs';

const test = (name, fn) => nodeTest(name, { timeout: 8000 }, fn);

// ASN.1 DER prefixes to wrap/unwrap Raw 32-byte X25519 keys for Node.js node:crypto
const X25519_PKCS8_PREFIX = Buffer.from('302e020100300506032b656e04220420', 'hex');
const X25519_SPKI_PREFIX = Buffer.from('302a300506032b656e032100', 'hex');

function x25519PrivateKeyFromRaw(raw32) {
  assert.equal(raw32.length, 32);
  return createPrivateKey({
    key: Buffer.concat([X25519_PKCS8_PREFIX, raw32]),
    format: 'der',
    type: 'pkcs8',
  });
}

function x25519PublicKeyFromRaw(raw32) {
  assert.equal(raw32.length, 32);
  return createPublicKey({
    key: Buffer.concat([X25519_SPKI_PREFIX, raw32]),
    format: 'der',
    type: 'spki',
  });
}

function x25519RawPublicKeyFromPrivate(privKey) {
  const spki = createPublicKey(privKey).export({ format: 'der', type: 'spki' });
  return spki.subarray(spki.length - 32);
}

function deriveStaticKeys(myPrivKey, peerPubKey, roomID) {
  const shared = diffieHellman({ privateKey: myPrivKey, publicKey: peerPubKey });
  const salt = Buffer.from(roomID, 'utf8');
  return {
    macToPhone: Buffer.from(hkdfSync('sha256', shared, salt, Buffer.from('luna-e2ee-v1:mac-to-phone', 'utf8'), 32)),
    phoneToMac: Buffer.from(hkdfSync('sha256', shared, salt, Buffer.from('luna-e2ee-v1:phone-to-mac', 'utf8'), 32)),
  };
}

function deriveHandshakeAuthKey(myStaticPriv, peerStaticPub, roomID) {
  const shared = diffieHellman({ privateKey: myStaticPriv, publicKey: peerStaticPub });
  return Buffer.from(hkdfSync('sha256', shared, Buffer.from(roomID, 'utf8'), Buffer.from('luna-e2ee-v1:handshake-auth', 'utf8'), 32));
}

function makeHelloFrame(role, myStaticPriv, peerStaticPub, myEphPriv, roomID) {
  const roleByte = role === 'mac' ? 0x01 : 0x02;
  const myStaticPubRaw = x25519RawPublicKeyFromPrivate(myStaticPriv);
  const myEphPubRaw = x25519RawPublicKeyFromPrivate(myEphPriv);
  const header = Buffer.concat([Buffer.from([0x10, roleByte]), myStaticPubRaw, myEphPubRaw]);
  const authKey = deriveHandshakeAuthKey(myStaticPriv, peerStaticPub, roomID);
  const tag = createHmac('sha256', authKey).update(header).update(Buffer.from(roomID, 'utf8')).digest();
  return Buffer.concat([header, tag]);
}

function deriveForwardSecretKeys(role, myStaticPriv, peerStaticPub, myEphPriv, peerEphPub, roomID) {
  const staticShared = diffieHellman({ privateKey: myStaticPriv, publicKey: peerStaticPub });
  const ephShared = diffieHellman({ privateKey: myEphPriv, publicKey: peerEphPub });
  const ikm = Buffer.concat([staticShared, ephShared]);

  const myStaticRaw = x25519RawPublicKeyFromPrivate(myStaticPriv);
  const peerStaticRaw = peerStaticPub.export({ format: 'der', type: 'spki' }).subarray(-32);
  const myEphRaw = x25519RawPublicKeyFromPrivate(myEphPriv);
  const peerEphRaw = peerEphPub.export({ format: 'der', type: 'spki' }).subarray(-32);

  const macStatic = role === 'mac' ? myStaticRaw : peerStaticRaw;
  const phoneStatic = role === 'phone' ? myStaticRaw : peerStaticRaw;
  const macEph = role === 'mac' ? myEphRaw : peerEphRaw;
  const phoneEph = role === 'phone' ? myEphRaw : peerEphRaw;

  const transcriptSalt = createHash('sha256')
    .update(Buffer.from(roomID, 'utf8'))
    .update(macStatic)
    .update(phoneStatic)
    .update(macEph)
    .update(phoneEph)
    .digest();

  return {
    macToPhone: Buffer.from(hkdfSync('sha256', ikm, transcriptSalt, Buffer.from('luna-e2ee-v1:pfs:mac-to-phone', 'utf8'), 32)),
    phoneToMac: Buffer.from(hkdfSync('sha256', ikm, transcriptSalt, Buffer.from('luna-e2ee-v1:pfs:phone-to-mac', 'utf8'), 32)),
  };
}

function makeNonce(direction, seq) {
  const buf = Buffer.alloc(12);
  buf.writeUInt32BE(direction, 0);
  buf.writeBigUInt64BE(BigInt(seq), 4);
  return buf;
}

function makeAAD(version, roomID, seq) {
  const roomBuf = Buffer.from(roomID, 'utf8');
  const seqBuf = Buffer.alloc(8);
  seqBuf.writeBigUInt64BE(BigInt(seq), 0);
  return Buffer.concat([Buffer.from([version]), roomBuf, seqBuf]);
}

function sealFrame(key, direction, seq, roomID, plaintext) {
  const version = 0x01;
  const nonce = makeNonce(direction, seq);
  const aad = makeAAD(version, roomID, seq);
  const cipher = createCipheriv('aes-256-gcm', key, nonce);
  cipher.setAAD(aad);
  const ct = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([Buffer.from([version]), nonce, ct, tag]);
}

function openFrame(key, expectedDirection, lastSeqRef, roomID, frame) {
  assert.ok(frame.length >= 29, 'frame too short');
  const version = frame[0];
  assert.equal(version, 0x01, 'unsupported version');
  const nonce = frame.subarray(1, 13);
  const dir = nonce.readUInt32BE(0);
  assert.equal(dir, expectedDirection, 'wrong direction');
  const seq = nonce.readBigUInt64BE(4);
  assert.ok(seq > 0n && seq > lastSeqRef.value, 'replayed sequence');
  const ct = frame.subarray(13, frame.length - 16);
  const tag = frame.subarray(frame.length - 16);
  const aad = makeAAD(version, roomID, seq);

  const decipher = createDecipheriv('aes-256-gcm', key, nonce);
  decipher.setAAD(aad);
  decipher.setAuthTag(tag);
  const plaintext = Buffer.concat([decipher.update(ct), decipher.final()]);
  lastSeqRef.value = seq;
  return plaintext;
}

// Golden vectors generated directly by Swift CryptoKit (`swift Scripts/test_e2ee_cipher.swift --emit-vectors`)
const SWIFT_GOLDEN = {
  room: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  macStaticPrivHex: '101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f',
  phoneStaticPrivHex: '303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f',
  macEphPrivHex: '505152535455565758595a5b5c5d5e5f606162636465666768696a6b6c6d6e6f',
  phoneEphPrivHex: '707172737475767778797a7b7c7d7e7f808182838485868788898a8b8c8d8e8f',
  macStaticPubHex: 'd89e3bad79437dbed9f843418304f460ff05c7fe81fe4a9577a804cb9367ff66',
  phoneStaticPubHex: '34e42d4af5ef94a07a3a84201b889d4cd1a743cb27b11b6a10438a8feb8e5847',
  macEphPubHex: '392d174a38b3b1beafaf1fe824870841c5fa531bc6eafdb6402c124664488c1c',
  phoneEphPubHex: '23b7bb8c91ae008711fb12846780bcdf1e065f821bdfec49f57e7c7dcd4c4823',
  macHelloHex: '1001d89e3bad79437dbed9f843418304f460ff05c7fe81fe4a9577a804cb9367ff66392d174a38b3b1beafaf1fe824870841c5fa531bc6eafdb6402c124664488c1c92b8f437810d99b68e76d0aaa8f10b1c897de0d52a25ff864353b4d6d765198a',
  phoneHelloHex: '100234e42d4af5ef94a07a3a84201b889d4cd1a743cb27b11b6a10438a8feb8e584723b7bb8c91ae008711fb12846780bcdf1e065f821bdfec49f57e7c7dcd4c4823450f37e0140abd45a5186097efcbf6e328af8374796db4b5e2ef6ac7dd1acada',
  staticM2PFrameHex: '010000000100000000000000012fdd2a2e8e8680b73bf0608384e9d7888a11bcc43bf4e8d96caeda6e10526d5210122c49a3d79e46f8cab76547725e0e',
  staticP2MFrameHex: '0100000002000000000000000124863e6c774e3e1dda34694e56003aee646e16da649fde87d0ecf63b83fa',
  pfsM2PFrameHex: '01000000010000000000000001aa3e0eeea6767b1408aa5047a3ae87f203d4f61183766a6909ebbc9b946ca790da6c55e9209b13283da458cc0fb1329c',
  pfsP2MFrameHex: '010000000200000000000000014e6120725f92b4be94a5f9f512f4be5204fa54738071190435b4d86dd80b2ff85ec6',
};

test('Swift CryptoKit <-> Node.js node:crypto: raw X25519 keys, static & PFS handshake/cipher frames match byte-for-byte', () => {
  const macStaticPriv = x25519PrivateKeyFromRaw(Buffer.from(SWIFT_GOLDEN.macStaticPrivHex, 'hex'));
  const phoneStaticPriv = x25519PrivateKeyFromRaw(Buffer.from(SWIFT_GOLDEN.phoneStaticPrivHex, 'hex'));
  const macEphPriv = x25519PrivateKeyFromRaw(Buffer.from(SWIFT_GOLDEN.macEphPrivHex, 'hex'));
  const phoneEphPriv = x25519PrivateKeyFromRaw(Buffer.from(SWIFT_GOLDEN.phoneEphPrivHex, 'hex'));

  const macStaticPubRaw = x25519RawPublicKeyFromPrivate(macStaticPriv);
  const phoneStaticPubRaw = x25519RawPublicKeyFromPrivate(phoneStaticPriv);
  const macEphPubRaw = x25519RawPublicKeyFromPrivate(macEphPriv);
  const phoneEphPubRaw = x25519RawPublicKeyFromPrivate(phoneEphPriv);

  assert.equal(macStaticPubRaw.toString('hex'), SWIFT_GOLDEN.macStaticPubHex);
  assert.equal(phoneStaticPubRaw.toString('hex'), SWIFT_GOLDEN.phoneStaticPubHex);
  assert.equal(macEphPubRaw.toString('hex'), SWIFT_GOLDEN.macEphPubHex);
  assert.equal(phoneEphPubRaw.toString('hex'), SWIFT_GOLDEN.phoneEphPubHex);

  const macStaticPub = x25519PublicKeyFromRaw(macStaticPubRaw);
  const phoneStaticPub = x25519PublicKeyFromRaw(phoneStaticPubRaw);
  const macEphPub = x25519PublicKeyFromRaw(macEphPubRaw);
  const phoneEphPub = x25519PublicKeyFromRaw(phoneEphPubRaw);

  // 1. Handshake Hello frames match Swift byte-for-byte
  const macHello = makeHelloFrame('mac', macStaticPriv, phoneStaticPub, macEphPriv, SWIFT_GOLDEN.room);
  const phoneHello = makeHelloFrame('phone', phoneStaticPriv, macStaticPub, phoneEphPriv, SWIFT_GOLDEN.room);
  assert.equal(macHello.toString('hex'), SWIFT_GOLDEN.macHelloHex);
  assert.equal(phoneHello.toString('hex'), SWIFT_GOLDEN.phoneHelloHex);

  // 2. Static mode seal & open match Swift byte-for-byte
  const staticKeysMac = deriveStaticKeys(macStaticPriv, phoneStaticPub, SWIFT_GOLDEN.room);
  const staticKeysPhone = deriveStaticKeys(phoneStaticPriv, macStaticPub, SWIFT_GOLDEN.room);
  assert.deepEqual(staticKeysMac.macToPhone, staticKeysPhone.macToPhone);
  assert.deepEqual(staticKeysMac.phoneToMac, staticKeysPhone.phoneToMac);

  const plaintext = Buffer.from('{"hello":"luna-e2ee-v1","seq":1}', 'utf8');
  const nodeStaticM2P = sealFrame(staticKeysMac.macToPhone, 0x00000001, 1, SWIFT_GOLDEN.room, plaintext);
  const nodeStaticP2M = sealFrame(staticKeysPhone.phoneToMac, 0x00000002, 1, SWIFT_GOLDEN.room, Buffer.from('ack-from-phone', 'utf8'));
  assert.equal(nodeStaticM2P.toString('hex'), SWIFT_GOLDEN.staticM2PFrameHex);
  assert.equal(nodeStaticP2M.toString('hex'), SWIFT_GOLDEN.staticP2MFrameHex);

  const staticSeq = { value: 0n };
  assert.deepEqual(
    openFrame(staticKeysPhone.macToPhone, 0x00000001, staticSeq, SWIFT_GOLDEN.room, Buffer.from(SWIFT_GOLDEN.staticM2PFrameHex, 'hex')),
    plaintext
  );
  // Replay must fail
  assert.throws(() =>
    openFrame(staticKeysPhone.macToPhone, 0x00000001, staticSeq, SWIFT_GOLDEN.room, Buffer.from(SWIFT_GOLDEN.staticM2PFrameHex, 'hex'))
  );

  // 3. PFS Ephemeral ECDH mode seal & open match Swift byte-for-byte
  const pfsMac = deriveForwardSecretKeys('mac', macStaticPriv, phoneStaticPub, macEphPriv, phoneEphPub, SWIFT_GOLDEN.room);
  const pfsPhone = deriveForwardSecretKeys('phone', phoneStaticPriv, macStaticPub, phoneEphPriv, macEphPub, SWIFT_GOLDEN.room);
  assert.deepEqual(pfsMac.macToPhone, pfsPhone.macToPhone);
  assert.deepEqual(pfsMac.phoneToMac, pfsPhone.phoneToMac);

  const nodePFSM2P = sealFrame(pfsMac.macToPhone, 0x00000001, 1, SWIFT_GOLDEN.room, plaintext);
  const nodePFSP2M = sealFrame(pfsPhone.phoneToMac, 0x00000002, 1, SWIFT_GOLDEN.room, Buffer.from('pfs-ack-from-phone', 'utf8'));
  assert.equal(nodePFSM2P.toString('hex'), SWIFT_GOLDEN.pfsM2PFrameHex);
  assert.equal(nodePFSP2M.toString('hex'), SWIFT_GOLDEN.pfsP2MFrameHex);

  const pfsSeq = { value: 0n };
  assert.deepEqual(
    openFrame(pfsPhone.macToPhone, 0x00000001, pfsSeq, SWIFT_GOLDEN.room, Buffer.from(SWIFT_GOLDEN.pfsM2PFrameHex, 'hex')),
    plaintext
  );
  // Tampered tag must fail
  const tampered = Buffer.from(SWIFT_GOLDEN.pfsM2PFrameHex, 'hex');
  tampered[tampered.length - 1] ^= 0x01;
  assert.throws(() => openFrame(pfsPhone.macToPhone, 0x00000001, { value: 0n }, SWIFT_GOLDEN.room, tampered));
});

test('blind Relay forwards E2EE handshake & ciphertext frames without plaintext visibility', async t => {
  const relay = createRelay();
  const addr = await relay.listen(0);
  const url = `ws://127.0.0.1:${addr.port}/pi-link/v1`;
  const sockets = [];
  t.after(async () => {
    for (const ws of sockets) ws.terminate();
    await relay.close();
  });

  const room = randomBytes(32).toString('hex');
  const connectRole = async role => {
    const ws = new WebSocket(url);
    sockets.push(ws);
    const messages = on(ws, 'message');
    await once(ws, 'open');
    ws.send(JSON.stringify({ type: 'join', room, role }));
    const ready = await messages.next();
    assert.deepEqual(JSON.parse(ready.value[0]), { type: 'ready' });
    return { ws, messages };
  };

  const mac = await connectRole('mac');
  const phone = await connectRole('phone');
  assert.deepEqual(JSON.parse((await mac.messages.next()).value[0]), { type: 'peer' });
  assert.deepEqual(JSON.parse((await phone.messages.next()).value[0]), { type: 'peer' });

  const macStaticPriv = x25519PrivateKeyFromRaw(randomBytes(32));
  const phoneStaticPriv = x25519PrivateKeyFromRaw(randomBytes(32));
  const macEphPriv = x25519PrivateKeyFromRaw(randomBytes(32));
  const phoneEphPriv = x25519PrivateKeyFromRaw(randomBytes(32));
  const macStaticPub = x25519PublicKeyFromRaw(x25519RawPublicKeyFromPrivate(macStaticPriv));
  const phoneStaticPub = x25519PublicKeyFromRaw(x25519RawPublicKeyFromPrivate(phoneStaticPriv));

  const macHello = makeHelloFrame('mac', macStaticPriv, phoneStaticPub, macEphPriv, room);
  const phoneHello = makeHelloFrame('phone', phoneStaticPriv, macStaticPub, phoneEphPriv, room);

  mac.ws.send(macHello);
  phone.ws.send(phoneHello);
  const [recvMacHello, recvMacBin] = (await phone.messages.next()).value;
  const [recvPhoneHello, recvPhoneBin] = (await mac.messages.next()).value;
  assert.equal(recvMacBin, true);
  assert.equal(recvPhoneBin, true);
  assert.deepEqual(recvMacHello, macHello);
  assert.deepEqual(recvPhoneHello, phoneHello);

  const pfsMac = deriveForwardSecretKeys(
    'mac', macStaticPriv, phoneStaticPub, macEphPriv,
    x25519PublicKeyFromRaw(recvPhoneHello.subarray(34, 66)), room
  );
  const pfsPhone = deriveForwardSecretKeys(
    'phone', phoneStaticPriv, macStaticPub, phoneEphPriv,
    x25519PublicKeyFromRaw(recvMacHello.subarray(34, 66)), room
  );

  const secretText = 'top-secret-prompt-never-visible-to-relay';
  const encryptedFrame = sealFrame(pfsMac.macToPhone, 0x00000001, 1, room, Buffer.from(secretText, 'utf8'));
  assert.equal(encryptedFrame.includes(Buffer.from(secretText, 'utf8')), false);

  mac.ws.send(encryptedFrame);
  const [forwarded, isBin] = (await phone.messages.next()).value;
  assert.equal(isBin, true);
  assert.deepEqual(forwarded, encryptedFrame);

  const decrypted = openFrame(pfsPhone.macToPhone, 0x00000001, { value: 0n }, room, forwarded);
  assert.equal(decrypted.toString('utf8'), secretText);
});
