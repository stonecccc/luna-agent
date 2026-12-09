import Foundation
import Testing
@testable import LunaCore

@Suite("Model Setup & Zero-Engine Onboarding Policy")
struct LunaModelSetupOnboardingPolicyTests {
    @Test("老用户 engines > 0 与离线探测失败 nil 一律零打扰，仅 engines == 0 弹引导")
    func zeroEngineOnboardingTriggerRules() {
        #expect(LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: true,
            engineCount: 0,
            dismissedInSession: false
        ) == true)

        // 老用户已有任意引擎 -> 零打扰
        #expect(LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: true,
            engineCount: 1,
            dismissedInSession: false
        ) == false)
        #expect(LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: true,
            engineCount: 9,
            dismissedInSession: false
        ) == false)

        // 离线或探测失败 -> 绝不误弹
        #expect(LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: true,
            engineCount: nil,
            dismissedInSession: false
        ) == false)

        // 未配对或本次会话已点稍后再说 -> 不弹
        #expect(LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: false,
            engineCount: 0,
            dismissedInSession: false
        ) == false)
        #expect(LunaModelSetupOnboardingPolicyCore.shouldPresentZeroEngineOnboarding(
            isConfigured: true,
            engineCount: 0,
            dismissedInSession: true
        ) == false)
    }

    @Test("解析 /api/health/engines 返回体")
    func parseEngineCountFromJSON() {
        #expect(LunaModelSetupOnboardingPolicyCore.parseEngineCount(from: Data("{\"app\":\"openmausbot\",\"engines\":9}".utf8)) == 9)
        #expect(LunaModelSetupOnboardingPolicyCore.parseEngineCount(from: Data("{\"app\":\"openmausbot\",\"engines\":0}".utf8)) == 0)
        #expect(LunaModelSetupOnboardingPolicyCore.parseEngineCount(from: Data("{}".utf8)) == nil)
        #expect(LunaModelSetupOnboardingPolicyCore.parseEngineCount(from: Data("not-json".utf8)) == nil)
    }

    @Test("快速接入预设不含私人子域名且覆盖主流模型服务")
    func quickPresetsAreGenericAndComplete() {
        let presets = LunaModelSetupOnboardingPolicyCore.quickServicePresets
        #expect(presets.count >= 5)
        #expect(presets.contains(where: { $0.id == "llmrelay" && $0.defaultURL == "https://llmrelay.ai/v1" }))
        #expect(presets.contains(where: { $0.id == "deepseek" }))
        #expect(presets.contains(where: { $0.id == "openai" && !$0.usesOpenAICompatEndpoint }))
        #expect(presets.contains(where: { $0.id == "anthropic" && !$0.usesOpenAICompatEndpoint }))
    }
}
