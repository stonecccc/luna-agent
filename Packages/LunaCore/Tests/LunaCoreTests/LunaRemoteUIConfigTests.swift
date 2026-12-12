import Foundation
import Testing
@testable import LunaCore

@Suite("LunaRemoteUIConfig Tests")
struct LunaRemoteUIConfigTests {
    @Test("Nil patches fall back to built-in defaults")
    func nilPatchesUseDefaults() {
        let resolved = LunaRemoteUIConfig.resolve(relayPatch: nil, capabilitiesPatch: nil)
        #expect(resolved == .defaults)
        #expect(resolved.board.leavesLimit == 4)
        #expect(resolved.board.silentTimeoutMinutes == 30)
        #expect(resolved.board.defaultBucketTitle == "日常与零散")
        #expect(resolved.assistant.healthActionsLimit == 3)
        #expect(resolved.prompts.healthTemperature == 0.25)
        #expect(resolved.quickPresets.videoShotEdits.count == 4)
        #expect(resolved.quickPresets.whiteboardEdgeLabels.count == 4)
        #expect(resolved.models.menuOptionsLimit == 12)
    }

    @Test("Partial JSON decodes cleanly with timeoutMinutes alias and clamps out-of-range values")
    func partialJSONAndClamping() throws {
        let json = """
        {
          "board": {
            "leavesLimit": 999,
            "timeoutMinutes": 2,
            "maxNodes": 5,
            "defaultBucketTitle": "  ",
            "issueKeywords": []
          },
          "assistant": {
            "healthActionsLimit": 0,
            "contextNoteMaxChars": 9999
          },
          "prompts": {
            "healthTemperature": 9.5,
            "healthMaxTokens": 50,
            "watchDiarySystemPrompt": ""
          },
          "quickPresets": {
            "videoShotEdits": [
              { "title": "更幽默", "symbolName": "face.smiling", "instruction": "加一点轻松幽默感" }
            ],
            "whiteboardEdgeLabels": ["先做", "阻塞中"]
          },
          "models": {
            "menuOptionsLimit": 1,
            "providerPreviewLimit": 99
          }
        }
        """
        let patch = try JSONDecoder().decode(LunaRemoteUIConfigPatch.self, from: Data(json.utf8))
        let resolved = LunaRemoteUIConfig.resolve(relayPatch: nil, capabilitiesPatch: patch)

        #expect(resolved.board.leavesLimit == 50)
        #expect(resolved.board.silentTimeoutMinutes == 5)
        #expect(resolved.board.maxNodes == 20)
        #expect(resolved.board.defaultBucketTitle == "日常与零散")
        #expect(resolved.board.issueKeywords == LunaRemoteUIConfig.BoardConfig.defaults.issueKeywords)

        #expect(resolved.assistant.healthActionsLimit == 1)
        #expect(resolved.assistant.contextNoteMaxChars == 1000)

        #expect(resolved.prompts.healthTemperature == 1.5)
        #expect(resolved.prompts.healthMaxTokens == 256)
        #expect(resolved.prompts.watchDiarySystemPrompt == LunaRemoteUIConfig.PromptsConfig
            .defaultWatchDiarySystemPrompt)

        #expect(resolved.quickPresets.videoShotEdits.count == 1)
        #expect(resolved.quickPresets.videoShotEdits[0].title == "更幽默")
        #expect(resolved.quickPresets.whiteboardEdgeLabels == ["先做", "阻塞中"])

        #expect(resolved.models.menuOptionsLimit == 3)
        #expect(resolved.models.providerPreviewLimit == 20)
    }

    @Test("Capabilities patch overlays relay patch without erasing untouched fields")
    func twoLayerOverlay() {
        let relay = LunaRemoteUIConfigPatch(
            board: .init(leavesLimit: 6, silentTimeoutMinutes: 45),
            assistant: .init(travelLimit: 7)
        )
        let capabilities = LunaRemoteUIConfigPatch(
            board: .init(leavesLimit: 9, defaultBucketTitle: "待整理")
        )
        let resolved = LunaRemoteUIConfig.resolve(relayPatch: relay, capabilitiesPatch: capabilities)
        #expect(resolved.board.leavesLimit == 9)
        #expect(resolved.board.silentTimeoutMinutes == 45)
        #expect(resolved.board.defaultBucketTitle == "待整理")
        #expect(resolved.assistant.travelLimit == 7)
    }

    @Test("Store persists patches across instances and resets cleanly")
    func storePersistenceAndReset() throws {
        let suiteName = "luna.test.uiconfig.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store1 = LunaUIConfigStore(defaults: defaults, storageKey: "test.key")
        store1.applyRemoteConfigPatch(.init(board: .init(silentTimeoutMinutes: 60)))
        store1.applyCapabilitiesPatch(.init(board: .init(leavesLimit: 7)))
        #expect(store1.current.board.leavesLimit == 7)
        #expect(store1.current.board.silentTimeoutMinutes == 60)

        let store2 = LunaUIConfigStore(defaults: defaults, storageKey: "test.key")
        #expect(store2.current.board.leavesLimit == 7)
        #expect(store2.current.board.silentTimeoutMinutes == 60)

        store2.reset()
        #expect(store2.current == .defaults)
    }
}
