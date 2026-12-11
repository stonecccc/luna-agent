import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { createRelay } from '../src/server.mjs';

async function startTestServer() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'luna-config-api-'));
  const relay = createRelay({
    configApi: {
      dataDir: dir,
      tokens: { default: 'test-secret-token-01', userB: 'user-b-token-02' },
    },
  });
  const addr = await relay.listen(0);
  const base = `http://127.0.0.1:${addr.port}`;
  return {
    base,
    dir,
    async close() {
      await relay.close();
      fs.rmSync(dir, { recursive: true, force: true });
    },
  };
}

test('config API enforces bearer auth and supports GET/PATCH/ETag/history/rollback', async () => {
  const srv = await startTestServer();
  try {
    // 1. Missing / wrong token rejected
    const unauth = await fetch(`${srv.base}/api/luna-config`);
    assert.equal(unauth.status, 401);
    const wrong = await fetch(`${srv.base}/api/luna-config`, {
      headers: { Authorization: 'Bearer wrong' },
    });
    assert.equal(wrong.status, 403);

    const authHeaders = {
      Authorization: 'Bearer test-secret-token-01',
      'Content-Type': 'application/json',
    };

    // 2. Initial GET returns v0 and ETag
    const g0 = await fetch(`${srv.base}/api/luna-config`, { headers: authHeaders });
    assert.equal(g0.status, 200);
    assert.equal(g0.headers.get('etag'), '"v0"');
    const j0 = await g0.json();
    assert.equal(j0.configVersion, 0);

    // 3. ETag 304 zero-payload check
    const g304 = await fetch(`${srv.base}/api/luna-config`, {
      headers: { ...authHeaders, 'If-None-Match': '"v0"' },
    });
    assert.equal(g304.status, 304);

    // 4. Invalid field rejected without mutating state
    const bad = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({ updatedBy: 'ai:assistant', config: { hackedField: true } }),
    });
    assert.equal(bad.status, 400);

    // 5. Invalid URL rejected
    const badUrl = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({ config: { api: { multicaServerURL: 'ftp://invalid.example.com' } } }),
    });
    assert.equal(badUrl.status, 400);

    // 6. Valid PATCH updates config, increments version, and redacts secrets by default
    const p1 = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({
        updatedBy: 'ai:assistant',
        summary: '更新工作区与公告板地址',
        config: {
          userNickname: '测试用户',
          api: {
            multicaServerURL: 'https://tasks.example.com',
            multicaToken: 'tok_demo_secret_123',
            groupBoardURL: 'https://board.example.com',
          },
        },
      }),
    });
    assert.equal(p1.status, 200);
    const j1 = await p1.json();
    assert.equal(j1.configVersion, 1);
    assert.equal(j1.updatedBy, 'ai:assistant');
    assert.equal(j1.config.api.multicaServerURL, 'https://tasks.example.com');
    assert.equal(j1.config.api.multicaToken, '***');

    // 7. GET with includeSecrets=1 returns full secret for authorized app sync
    const gFull = await fetch(`${srv.base}/api/luna-config?includeSecrets=1`, {
      headers: authHeaders,
    });
    const jFull = await gFull.json();
    assert.equal(jFull.config.api.multicaToken, 'tok_demo_secret_123');

    // 8. Second PATCH then history + rollback
    const p2 = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({
        updatedBy: 'ai:assistant',
        summary: '临时切换备用地址',
        config: { api: { groupBoardURL: 'https://board-v2.example.com' } },
      }),
    });
    assert.equal(p2.status, 200);
    assert.equal((await p2.json()).configVersion, 2);

    const hist = await fetch(`${srv.base}/api/luna-config/history`, { headers: authHeaders });
    const jHist = await hist.json();
    assert.equal(jHist.currentVersion, 2);
    assert.equal(jHist.history.length, 2);
    assert.equal(jHist.history[0].version, 1);
    assert.equal(jHist.history[0].config.api.multicaToken, '***');

    const rb = await fetch(`${srv.base}/api/luna-config/rollback`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ updatedBy: 'ai:assistant', targetVersion: 1 }),
    });
    assert.equal(rb.status, 200);
    const jRb = await rb.json();
    assert.equal(jRb.configVersion, 3);
    assert.equal(jRb.rolledBackTo, 1);
    assert.equal(jRb.config.api.groupBoardURL, 'https://board.example.com');

    // 9. Profile isolation
    const cross = await fetch(`${srv.base}/api/luna-config?profile=userB`, {
      headers: authHeaders,
    });
    assert.equal(cross.status, 403);
    const userBOk = await fetch(`${srv.base}/api/luna-config?profile=userB`, {
      headers: { Authorization: 'Bearer user-b-token-02' },
    });
    assert.equal(userBOk.status, 200);
    assert.equal((await userBOk.json()).configVersion, 0);
  } finally {
    await srv.close();
  }
});

test('announcements API supports publish with auth and ETag polling', async () => {
  const srv = await startTestServer();
  try {
    const postDenied = await fetch(`${srv.base}/api/luna-announcements`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ id: 'ann-1', title: '测试公告', highlights: ['亮点1'] }),
    });
    assert.equal(postDenied.status, 401);

    const postOk = await fetch(`${srv.base}/api/luna-announcements`, {
      method: 'POST',
      headers: { Authorization: 'Bearer test-secret-token-01', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        id: 'ann-2026-12',
        version: '1.2.0',
        build: '2026120303',
        title: 'Luna Agent 1.2.0 更新说明',
        highlights: ['支持 AI 远程调整 App 配置', '新增版本更新弹窗与新用户引导'],
        actionHint: '打开设置可随时回看历史更新',
      }),
    });
    assert.equal(postOk.status, 201);

    const list1 = await fetch(`${srv.base}/api/luna-announcements`);
    assert.equal(list1.status, 200);
    const etag = list1.headers.get('etag');
    const jList = await list1.json();
    assert.equal(jList.announcements.length, 1);
    assert.equal(jList.announcements[0].id, 'ann-2026-12');

    const list304 = await fetch(`${srv.base}/api/luna-announcements`, {
      headers: { 'If-None-Match': etag },
    });
    assert.equal(list304.status, 304);
  } finally {
    await srv.close();
  }
});

test('P1-3 regression: concurrent PATCH updates to different fields lose zero updates across 30 rounds', async () => {
  const srv = await startTestServer();
  try {
    const authHeaders = {
      Authorization: 'Bearer test-secret-token-01',
      'Content-Type': 'application/json',
    };
    const rounds = 30;
    for (let i = 1; i <= rounds; i += 1) {
      const nick = `用户_${i}`;
      const boardUrl = `https://board-${i}.example.com`;
      const profileName = `环境_${i}`;
      const multicaUrl = `https://multica-${i}.example.com`;

      const [r1, r2] = await Promise.all([
        fetch(`${srv.base}/api/luna-config`, {
          method: 'PATCH',
          headers: authHeaders,
          body: JSON.stringify({
            updatedBy: `writer-a-${i}`,
            config: {
              userNickname: nick,
              api: { groupBoardURL: boardUrl },
            },
          }),
        }),
        fetch(`${srv.base}/api/luna-config`, {
          method: 'PATCH',
          headers: authHeaders,
          body: JSON.stringify({
            updatedBy: `writer-b-${i}`,
            config: {
              profileName,
              api: { multicaServerURL: multicaUrl },
            },
          }),
        }),
      ]);

      assert.equal(r1.status, 200);
      assert.equal(r2.status, 200);

      const getRes = await fetch(`${srv.base}/api/luna-config`, { headers: authHeaders });
      assert.equal(getRes.status, 200);
      const state = await getRes.json();
      assert.equal(state.configVersion, i * 2, `round ${i} configVersion mismatch`);
      assert.equal(state.config.userNickname, nick, `round ${i} lost userNickname`);
      assert.equal(state.config.api.groupBoardURL, boardUrl, `round ${i} lost groupBoardURL`);
      assert.equal(state.config.profileName, profileName, `round ${i} lost profileName`);
      assert.equal(
        state.config.api.multicaServerURL,
        multicaUrl,
        `round ${i} lost multicaServerURL`,
      );
    }

    // Verify persisted disk file matches final state
    const diskState = JSON.parse(
      fs.readFileSync(path.join(srv.dir, 'profile-default.json'), 'utf8'),
    );
    assert.equal(diskState.configVersion, rounds * 2);
    assert.equal(diskState.config.userNickname, `用户_${rounds}`);
    assert.equal(diskState.config.profileName, `环境_${rounds}`);
    assert.equal(diskState.config.api.groupBoardURL, `https://board-${rounds}.example.com`);
    assert.equal(diskState.config.api.multicaServerURL, `https://multica-${rounds}.example.com`);
  } finally {
    await srv.close();
  }
});

test('P0/P1 regression: uiConfig whitelist, section deep merge, legacy alias, and null reset', async () => {
  const srv = await startTestServer();
  const authHeaders = {
    Authorization: 'Bearer test-secret-token-01',
    'Content-Type': 'application/json',
  };
  try {
    // 1. Write board + workbench sections
    const r1 = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({
        updatedBy: 'benben',
        summary: '下发 uiConfig 远程参数',
        config: {
          uiConfig: {
            board: { leavesLimit: 6, silentTimeoutMinutes: 45 },
            workbench: {
              sectionOrder: ['bots', 'groupBoard', 'whiteboards'],
              labelOverrides: { groupBoard: '任务总览' },
            },
          },
        },
      }),
    });
    assert.equal(r1.status, 200);
    const j1 = await r1.json();
    assert.equal(j1.config.uiConfig.board.leavesLimit, 6);
    assert.equal(j1.config.uiConfig.board.silentTimeoutMinutes, 45);
    assert.equal(j1.config.uiConfig.workbench.labelOverrides.groupBoard, '任务总览');

    // 2. Partial merge preserves existing fields & normalizes legacy whiteboard alias
    const r2 = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({
        config: {
          uiConfig: {
            whiteboard: { branchesLimit: 12 },
            prompts: { healthTemperature: 0.2 },
          },
        },
      }),
    });
    assert.equal(r2.status, 200);
    const j2 = await r2.json();
    assert.equal(j2.config.uiConfig.board.leavesLimit, 6);
    assert.equal(j2.config.uiConfig.board.branchesLimit, 12);
    assert.equal(j2.config.uiConfig.prompts.healthTemperature, 0.2);
    assert.equal(j2.config.uiConfig.workbench.labelOverrides.groupBoard, '任务总览');

    // 3. Reject unknown uiConfig section with 400
    const bad = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({
        config: { uiConfig: { unknownSection: { foo: 1 } } },
      }),
    });
    assert.equal(bad.status, 400);

    // 4. Null clears uiConfig cleanly
    const clear = await fetch(`${srv.base}/api/luna-config`, {
      method: 'PATCH',
      headers: authHeaders,
      body: JSON.stringify({
        config: { uiConfig: null },
      }),
    });
    assert.equal(clear.status, 200);
    const jc = await clear.json();
    assert.equal(jc.config.uiConfig, undefined);
  } finally {
    await srv.close();
  }
});
