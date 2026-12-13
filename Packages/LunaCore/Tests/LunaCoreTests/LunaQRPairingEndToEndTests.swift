import Foundation
import Testing
@testable import LunaConnectKit

struct LunaQRPairingEndToEndTests {

    @Test("默认官方中转优先 CN2 GIA relay.llmrelay.ai 并保留 llmrelay.ai 兜底与旧码兼容，私有化支持自定义覆盖")
    func relayConfigResolvesOfficialAndPrivateModes() {
        let official = LunaMeshRelayConfig.resolveRelayBaseURL(
            deploymentModeRaw: "official_relay",
            customRelayBaseURL: ""
        )
        #expect(official == "https://relay.llmrelay.ai")
        #expect(LunaMeshRelayConfig.tunnelWebSocketURL(from: official!)?.absoluteString == "wss://relay.llmrelay.ai/luna-mesh/tunnel")
        #expect(LunaMeshRelayConfig.publicNodeBaseURL(relayBaseURL: official!, nodeId: "ln_abc1234567890") == "https://relay.llmrelay.ai/n/ln_abc1234567890")

        // 官方模式下即使配置里存的是模型中转 https://llmrelay.ai，隧道仍优先走 CN2 GIA relay.llmrelay.ai 并保留 llmrelay.ai 兜底
        let candidates = LunaMeshRelayConfig.resolveRelayBaseURLCandidates(
            deploymentModeRaw: "official_relay",
            customRelayBaseURL: "https://llmrelay.ai"
        )
        #expect(candidates == ["https://relay.llmrelay.ai", "https://llmrelay.ai"])
        #expect(LunaMeshRelayConfig.isOfficialMeshRelayURL("https://relay.llmrelay.ai") == true)
        #expect(LunaMeshRelayConfig.isOfficialMeshRelayURL("https://llmrelay.ai") == true)

        let custom = LunaMeshRelayConfig.resolveRelayBaseURL(
            deploymentModeRaw: "private_deployment",
            customRelayBaseURL: "https://relay.example.com/v1/"
        )
        #expect(custom == "https://relay.example.com")
        #expect(LunaMeshRelayConfig.tunnelWebSocketURL(from: custom!)?.absoluteString == "wss://relay.example.com/luna-mesh/tunnel")

        let emptyPrivate = LunaMeshRelayConfig.resolveRelayBaseURL(
            deploymentModeRaw: "private_deployment",
            customRelayBaseURL: "   "
        )
        #expect(emptyPrivate == nil)
    }

    @Test("节点 ID 与隧道密钥生成满足 Relay 协议校验且单次响应头清洗与反代头注入正确")
    func identityAndWireCodecContract() {
        let nodeId = LunaMeshRelayIdentity.generateNodeId()
        let secret = LunaMeshRelayIdentity.generateTunnelSecret()
        #expect(LunaMeshRelayIdentity.isValidNodeId(nodeId))
        #expect(LunaMeshRelayIdentity.isValidTunnelSecret(secret))

        let regJSON = LunaMeshRelayWireCodec.encodeRegisterFrame(nodeId: nodeId, tunnelSecret: secret)
        #expect(regJSON != nil)
        let forwarded = LunaMeshRelayWireCodec.buildUpstreamHeaders(
            incoming: [
                "authorization": "Bearer tok_123",
                "accept-encoding": "gzip, deflate, br",
                "connection": "keep-alive",
                "forwarded": "for=1.2.3.4;proto=https",
                "host": "llmrelay.ai",
                "x-forwarded-for": "1.2.3.4",
            ],
            targetHost: "127.0.0.1:8799"
        )
        #expect(forwarded["authorization"] == "Bearer tok_123")
        #expect(forwarded["accept-encoding"] == "identity")
        #expect(forwarded["connection"] == nil)
        #expect(forwarded["forwarded"] == nil)
        #expect(forwarded["host"] == "127.0.0.1:8799")
        #expect(forwarded["x-forwarded-for"] == "203.0.113.10")
        #expect(forwarded["x-forwarded-proto"] == "https")
        #expect(forwarded["x-luna-relay-forwarded"] == "1")
    }

    @Test("P0 #1 回归：响应头编码必须剥离 content-encoding 与 content-length 防手机端 -1016 解码失败")
    func responseHeadStripsContentEncodingAndContentLength() throws {
        let frame = try #require(
            LunaMeshRelayWireCodec.encodeResponseHead(
                rid: "rid-gzip-1",
                status: 200,
                headers: [
                    "Content-Type": "application/json; charset=utf-8",
                    "Content-Encoding": "gzip",
                    "Content-Length": "42",
                    "Forwarded": "for=10.0.0.1",
                    "Cache-Control": "no-store",
                ]
            )
        )
        let data = try #require(frame.data(using: .utf8))
        let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let headers = try #require(obj["headers"] as? [String: String])
        #expect(headers["content-type"] == "application/json; charset=utf-8")
        #expect(headers["cache-control"] == "no-store")
        #expect(headers["content-encoding"] == nil)
        #expect(headers["content-length"] == nil)
        #expect(headers["forwarded"] == nil)
    }

    @Test("P0 #2 回归：严格校验上游同源（scheme/host/port），拦截 // 与 @ 路径注入 SSRF")
    func validatedUpstreamURLRejectsCrossOriginInjection() {
        let valid = LunaMeshRelayWireCodec.validatedUpstreamURL(
            targetBaseURL: "http://127.0.0.1:8799",
            path: "/api/bots?messages=0&compact=1"
        )
        #expect(valid?.absoluteString == "http://127.0.0.1:8799/api/bots?messages=0&compact=1")

        #expect(
            LunaMeshRelayWireCodec.validatedUpstreamURL(
                targetBaseURL: "http://127.0.0.1:8799",
                path: "//evil.example/steal"
            ) == nil
        )
        #expect(
            LunaMeshRelayWireCodec.validatedUpstreamURL(
                targetBaseURL: "http://127.0.0.1:8799",
                path: "@evil.example/steal"
            )?.host == "127.0.0.1"
        )
        #expect(
            LunaMeshRelayWireCodec.validatedUpstreamURL(
                targetBaseURL: "http://127.0.0.1:8799",
                path: ":9999/other-port"
            )?.port == 8799
        )
    }

    @Test("探测 /api/luna/ping 遇到原版 OpenMausBot 代理 403/401/404 时必须允许回退 .well-known")
    func pingFallbackAllowsProxy403And401And404() {
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(404) == true)
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(403) == true)
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(401) == true)
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(200) == true)
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(429) == false)
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(502) == false)
        #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(503) == false)
    }

    @Test("真实端到端：零配置新用户 Mac 出码（仅公网中转可达）→ iOS 5G 扫码解析 → 探测回退 → 兑换 Token → 鉴权拉取 Bot")
    func endToEndCrossNetworkQRPairingViaLiveRelayTunnel() async throws {
        // 找到仓库根目录下的 Relay/src/mesh-relay.mjs，用真实 Node Relay + 模拟本机 OpenMausBot 验证完整链路
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent() // LunaCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // LunaCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
        var relayDir = repoRoot.appendingPathComponent("Relay")
        if !FileManager.default.fileExists(atPath: relayDir.appendingPathComponent("node_modules/ws").path) {
            let gitFile = repoRoot.appendingPathComponent(".git")
            if let gitPtr = try? String(contentsOf: gitFile, encoding: .utf8),
               let range = gitPtr.range(of: "gitdir:") {
                let rawDir = gitPtr[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                let mainRepo = URL(fileURLWithPath: rawDir)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                let mainRelay = mainRepo.appendingPathComponent("Relay")
                if FileManager.default.fileExists(atPath: mainRelay.appendingPathComponent("node_modules/ws").path) {
                    relayDir = mainRelay
                }
            }
        }
        let meshRelayPath = relayDir.appendingPathComponent("src/mesh-relay.mjs").path
        guard FileManager.default.fileExists(atPath: meshRelayPath) else {
            Issue.record("Missing Relay/src/mesh-relay.mjs at \(meshRelayPath)")
            return
        }

        let harnessScript = """
        import http from 'node:http';
        import zlib from 'node:zlib';
        import { createMeshRelay } from \(String(reflecting: meshRelayPath));

        const EXPECTED_ENV_ID = 'env-e2e-clean-user-01';
        const PAIR_CODE = 'omb_pair_e2eTestCode123456789012345678901234567';
        const ISSUED_TOKEN = 'omb_tok_e2eIssuedLongTermToken999';

        // 1. 模拟仅监听 127.0.0.1 的原版 OpenMausBot（无私人伴生网关、开启代理 403 鉴权边界）
        const localServer = http.createServer((req, res) => {
          const url = (req.url || '/').split('?')[0];
          const isProxied = Boolean(req.headers['x-forwarded-for']);
          const auth = String(req.headers['authorization'] || '');
          const chunks = [];
          req.on('data', (c) => chunks.push(c));
          req.on('end', () => {
            if (req.method === 'GET' && url === '/.well-known/openmausbot/environment') {
              res.writeHead(200, { 'Content-Type': 'application/json' });
              res.end(JSON.stringify({ environmentId: EXPECTED_ENV_ID, label: 'New User Mac', platform: 'darwin' }));
              return;
            }
            if (req.method === 'POST' && url === '/api/auth/pair') {
              const body = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
              if (body.code === PAIR_CODE) {
                res.writeHead(200, { 'Content-Type': 'application/json' });
                res.end(JSON.stringify({
                  token: ISSUED_TOKEN,
                  environment: { environmentId: EXPECTED_ENV_ID, label: 'New User Mac' }
                }));
                return;
              }
              res.writeHead(400, { 'Content-Type': 'application/json' });
              res.end(JSON.stringify({ error: 'invalid_code' }));
              return;
            }
            if (isProxied && auth !== `Bearer ${ISSUED_TOKEN}`) {
              res.writeHead(403, { 'Content-Type': 'application/json' });
              res.end(JSON.stringify({ error: 'forbidden: proxy requires pairing', errorKey: 'serverError.auth.proxyPair' }));
              return;
            }
            if (req.method === 'GET' && url === '/api/luna/ping') {
              res.writeHead(404, { 'Content-Type': 'application/json' });
              res.end(JSON.stringify({ error: 'no route: GET /api/luna/ping' }));
              return;
            }
            if (req.method === 'GET' && url === '/api/bots') {
              res.writeHead(200, { 'Content-Type': 'application/json' });
              res.end(JSON.stringify({ bots: [{ id: 'bot-1', name: 'NewUserAssistant' }] }));
              return;
            }
            if (req.method === 'GET' && url === '/api/gzip-test') {
              const gz = zlib.gzipSync(Buffer.from(JSON.stringify({ ok: true, mode: 'gzip' })));
              res.writeHead(200, {
                'Content-Type': 'application/json',
                'Content-Encoding': 'gzip',
                'Content-Length': String(gz.length),
              });
              res.end(gz);
              return;
            }
            if (req.method === 'GET' && url === '/api/redirect-test') {
              res.writeHead(302, { Location: 'http://127.0.0.1:1/internal-secret' });
              res.end();
              return;
            }
            res.writeHead(404, { 'Content-Type': 'application/json' });
            res.end(JSON.stringify({ error: 'not_found' }));
          });
        });

        // 2. 启动真实 luna-mesh-relay 服务端
        const relay = createMeshRelay();
        const relayServer = http.createServer((req, res) => {
          if (relay.handleHttp(req, res)) return;
          res.writeHead(404);
          res.end('not found');
        });
        relayServer.on('upgrade', (req, socket, head) => {
          if (!relay.handleUpgrade(req, socket, head)) socket.destroy();
        });

        await new Promise((resolve) => localServer.listen(0, '127.0.0.1', resolve));
        await new Promise((resolve) => relayServer.listen(0, '127.0.0.1', resolve));
        const info = {
          localPort: localServer.address().port,
          relayPort: relayServer.address().port,
        };
        process.stdout.write(JSON.stringify(info) + '\\n');
        process.stdin.resume();
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["node", "--input-type=module", "-e", harnessScript]
        proc.currentDirectoryURL = relayDir
        let outPipe = Pipe()
        let inPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardInput = inPipe
        try proc.run()
        defer {
            proc.terminate()
            proc.waitUntilExit()
        }

        // 读取首行端口 JSON
        var lineData = Data()
        let handle = outPipe.fileHandleForReading
        while true {
            let chunk = handle.readData(ofLength: 1)
            if chunk.isEmpty || chunk.first == UInt8(ascii: "\n") { break }
            lineData.append(chunk)
        }
        let portsObj = try JSONSerialization.jsonObject(with: lineData) as? [String: Int]
        let localPort = try #require(portsObj?["localPort"])
        let relayPort = try #require(portsObj?["relayPort"])

        let localBaseURL = "http://127.0.0.1:\(localPort)"
        let relayBaseURL = "http://127.0.0.1:\(relayPort)"
        let nodeId = LunaMeshRelayIdentity.generateNodeId()
        let secret = LunaMeshRelayIdentity.generateTunnelSecret()

        // Step A: Mac 端原生隧道客户端出站连上 Relay 并注册
        let tunnel = LunaMeshRelayTunnelClient()
        defer { Task { await tunnel.stop() } }
        let publicNodeURL = await tunnel.ensureConnected(
            targetBaseURL: localBaseURL,
            relayBaseURL: relayBaseURL,
            nodeId: nodeId,
            tunnelSecret: secret,
            timeoutSeconds: 5.0
        )
        #expect(publicNodeURL == "\(relayBaseURL)/n/\(nodeId)")

        // Step B: Mac 端生成 V3 配对二维码（包含不可达 LAN + 官方 CN2 GIA 公网中转 + 旧域名兼容）
        let httpsSimulatedRelay = "https://relay.llmrelay.ai/n/\(nodeId)"
        let legacySimulatedRelay = "https://llmrelay.ai/n/\(nodeId)"
        let qrURL = try #require(
            LunaPairPayloadParser.buildV3PairURL(
                pairCode: "omb_pair_e2eTestCode123456789012345678901234567",
                expiresAtEpochSeconds: Date().addingTimeInterval(300).timeIntervalSince1970,
                envId: "env-e2e-clean-user-01",
                serverId: nil,
                directConnectCertFingerprint: nil,
                hostName: "New User Mac",
                endpoints: [
                    LunaPairEndpointSpec(kind: .lan, url: "http://198.51.100.250:8799", priority: 10),
                    LunaPairEndpointSpec(kind: .publicEndpoint, url: httpsSimulatedRelay, priority: 40),
                    LunaPairEndpointSpec(kind: .publicEndpoint, url: legacySimulatedRelay, priority: 45),
                ]
            )
        )

        // Step C: iOS 端扫码解析 V3 二维码，验证同时识别新版 relay.llmrelay.ai 与旧版 llmrelay.ai 端点
        let parsed = try #require(LunaPairPayloadParser.parse(raw: qrURL))
        #expect(parsed.requiresOneTimeRedemption == true)
        #expect(parsed.envId == "env-e2e-clean-user-01")
        #expect(parsed.endpoints.contains(where: { $0.kind == .publicEndpoint && $0.url == httpsSimulatedRelay }))
        #expect(parsed.endpoints.contains(where: { $0.kind == .publicEndpoint && $0.url == legacySimulatedRelay }))

        let liveRelaySpec = LunaPairEndpointSpec(kind: .publicEndpoint, url: "\(relayBaseURL)/n/\(nodeId)", priority: 40)
        let unreachableLAN = LunaPairEndpointSpec(kind: .lan, url: "http://198.51.100.250:8799", priority: 10)

        // Step D: iOS 5G 跨网竞速探测：先探 /api/luna/ping（被 OpenMausBot 代理鉴权返回 403），
        // 按修复后策略回退 /.well-known/openmausbot/environment 拿到 environmentId 并通过核验！
        let winner = await LunaHappyEyeballsRacer.raceStaggered(
            candidates: [unreachableLAN, liveRelaySpec],
            expectedEnvId: parsed.envId,
            isOnCellularOnly: true,
            probe: { spec, timeout in
                let pingURL = URL(string: spec.url + "/api/luna/ping")!
                var pingReq = URLRequest(url: pingURL, timeoutInterval: timeout)
                pingReq.httpMethod = "GET"
                let (_, pingResp) = try! await URLSession.shared.data(for: pingReq)
                let pingStatus = (pingResp as! HTTPURLResponse).statusCode
                #expect(pingStatus == 403)
                #expect(LunaMeshRelayConfig.shouldFallbackToEnvironmentAfterPingStatus(pingStatus) == true)

                let envURL = URL(string: spec.url + "/.well-known/openmausbot/environment")!
                let (envData, envResp) = try! await URLSession.shared.data(from: envURL)
                let envHttp = envResp as! HTTPURLResponse
                let envObj = (try? JSONSerialization.jsonObject(with: envData) as? [String: Any]) ?? [:]
                return LunaEndpointProbeOutcome(
                    endpoint: spec,
                    reachable: (200...299).contains(envHttp.statusCode),
                    latencyMs: 12,
                    returnedEnvId: envObj["environmentId"] as? String,
                    hostName: envObj["label"] as? String
                )
            }
        )
        let resolvedWinner = try #require(winner)
        #expect(resolvedWinner.endpoint.url == liveRelaySpec.url)
        #expect(resolvedWinner.returnedEnvId == "env-e2e-clean-user-01")

        // Step E: 安全边界验证 — 无 Token 直接经中转请求 /api/bots 必须被 OpenMausBot 403 拦下！
        let (_, unauthResp) = try await URLSession.shared.data(from: URL(string: resolvedWinner.endpoint.url + "/api/bots")!)
        #expect((unauthResp as? HTTPURLResponse)?.statusCode == 403)

        // Step F: 经中转调用 POST /api/auth/pair 兑换一次性码，再持新 Token 拉取 /api/bots 成功！
        var pairReq = URLRequest(url: URL(string: resolvedWinner.endpoint.url + "/api/auth/pair")!)
        pairReq.httpMethod = "POST"
        pairReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairReq.httpBody = try JSONSerialization.data(withJSONObject: ["code": parsed.pairCode!, "label": "iPhone · Luna Agent"])
        let (pairData, pairResp) = try await URLSession.shared.data(for: pairReq)
        #expect((pairResp as? HTTPURLResponse)?.statusCode == 200)
        let pairObj = try #require(JSONSerialization.jsonObject(with: pairData) as? [String: Any])
        let issuedToken = try #require(pairObj["token"] as? String)
        #expect(issuedToken == "omb_tok_e2eIssuedLongTermToken999")

        var botsReq = URLRequest(url: URL(string: resolvedWinner.endpoint.url + "/api/bots")!)
        botsReq.setValue("Bearer \(issuedToken)", forHTTPHeaderField: "Authorization")
        let (botsData, botsResp) = try await URLSession.shared.data(for: botsReq)
        #expect((botsResp as? HTTPURLResponse)?.statusCode == 200)
        let botsObj = try #require(JSONSerialization.jsonObject(with: botsData) as? [String: Any])
        let bots = try #require(botsObj["bots"] as? [[String: Any]])
        #expect(bots.count == 1)
        #expect((bots.first?["name"] as? String) == "NewUserAssistant")

        // Step G: P0 #1 实测 — 上游即使强制返回 gzip，经隧道转发到手机端 URLSession 也能无 -1016 正常解码 JSON！
        var gzReq = URLRequest(url: URL(string: resolvedWinner.endpoint.url + "/api/gzip-test")!)
        gzReq.setValue("Bearer \(issuedToken)", forHTTPHeaderField: "Authorization")
        let (gzData, gzResp) = try await URLSession.shared.data(for: gzReq)
        let gzHttp = try #require(gzResp as? HTTPURLResponse)
        #expect(gzHttp.statusCode == 200)
        #expect(gzHttp.value(forHTTPHeaderField: "Content-Encoding") == nil)
        let gzObj = try #require(JSONSerialization.jsonObject(with: gzData) as? [String: Any])
        #expect((gzObj["ok"] as? Bool) == true)

        // Step H: P0 #2 实测 — 上游返回 302 重定向时，隧道绝不自动跟随跳转，原样透传 302 + Location 给客户端！
        final class TestNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
            func urlSession(
                _ session: URLSession,
                task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) {
                completionHandler(nil)
            }
        }
        let noRedirectSession = URLSession(configuration: .ephemeral, delegate: TestNoRedirect(), delegateQueue: nil)
        var redirReq = URLRequest(url: URL(string: resolvedWinner.endpoint.url + "/api/redirect-test")!)
        redirReq.setValue("Bearer \(issuedToken)", forHTTPHeaderField: "Authorization")
        let (_, redirResp) = try await noRedirectSession.data(for: redirReq)
        let redirHttp = try #require(redirResp as? HTTPURLResponse)
        #expect(redirHttp.statusCode == 302)
        #expect(redirHttp.value(forHTTPHeaderField: "Location") == "http://127.0.0.1:1/internal-secret")
    }

    @Test("P0 回归：私有化部署枚举值 private-deployment（连字符）在未填自建中转时绝不回落官方中转")
    func privateDeploymentHyphenNeverFallsBackToOfficialRelay() {
        for rawMode in ["private-deployment", "private_deployment", "private", "PRIVATE-DEPLOYMENT"] {
            let emptyCandidates = LunaMeshRelayConfig.resolveRelayBaseURLCandidates(
                deploymentModeRaw: rawMode,
                customRelayBaseURL: ""
            )
            #expect(emptyCandidates.isEmpty, "模式 \(rawMode) 空地址时不得回落官方中转")

            let customCandidates = LunaMeshRelayConfig.resolveRelayBaseURLCandidates(
                deploymentModeRaw: rawMode,
                customRelayBaseURL: "https://relay.corp.internal/v1"
            )
            #expect(customCandidates == ["https://relay.corp.internal"])
        }
    }
}
