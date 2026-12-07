import path from 'node:path';

async function unsafeExamples(req, url, token, baseDir) {
  // ruleid: luna-js-cross-origin-bearer-fetch
  await fetch('http://example.com/api', {
    method: 'GET',
    headers: { Authorization: `Bearer ${token}` },
  });

  // ruleid: luna-js-cross-origin-bearer-fetch
  await fetch('https://third-party.example.com/hook', {
    headers: { Authorization: req.headers.authorization },
  });

  // ruleid: luna-js-path-traversal-from-request
  const p1 = path.join(baseDir, req.url);

  // ruleid: luna-js-path-traversal-from-request
  const p2 = path.resolve(baseDir, url.pathname);

  // ruleid: luna-js-dangerous-eval-or-tls-bypass
  const res = eval('1 + 1');

  // ruleid: luna-js-dangerous-eval-or-tls-bypass
  const agentOpts = { rejectUnauthorized: false };

  return { p1, p2, res, agentOpts };
}

async function safeExamples(token, baseDir) {
  // ok: luna-js-cross-origin-bearer-fetch
  await fetch('https://gateway.example.com/api', {
    method: 'GET',
    headers: { Authorization: `Bearer ${token}` },
  });

  // ok: luna-js-cross-origin-bearer-fetch
  await fetch('http://127.0.0.1:8787/health', {
    method: 'GET',
    headers: { Authorization: `Bearer ${token}` },
  });

  // ok: luna-js-path-traversal-from-request
  const safePath = path.join(baseDir, 'tokens.json');
  return safePath;
}
