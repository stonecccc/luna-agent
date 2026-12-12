import Foundation
import Testing
@testable import LunaConnectKit

struct LunaMeshNodeIdentityPolicyTests {

    @Test("MacBook Pro 远程连接 Mac mini 时，绝不把客户端本机名 mbp 错写成服务端节点名")
    func remoteRegistrationNeverUsesLocalClientHostName() {
        let resolved = LunaMeshNodeIdentityPolicy.resolveNodeDisplayNameForRegistration(
            isLoopback: false,
            serverReportedName: nil,
            existingDisplayName: nil,
            localClientHostName: "mbp",
            remoteHostFromURL: "mac-mini.local"
        )
        #expect(resolved == "mac-mini.local")
        #expect(resolved != "mbp")
    }

    @Test("已有正确节点名 Mac mini 时，远端客户端注册必须保留而非覆写为 mbp")
    func remoteRegistrationPreservesExistingServerName() {
        let resolved = LunaMeshNodeIdentityPolicy.resolveNodeDisplayNameForRegistration(
            isLoopback: false,
            serverReportedName: nil,
            existingDisplayName: "Mac mini",
            localClientHostName: "mbp",
            remoteHostFromURL: "198.51.100.10"
        )
        #expect(resolved == "Mac mini")
    }

    @Test("仅当连接本机回环地址且无服务端命名时，才允许使用本机主机名")
    func loopbackRegistrationMayUseLocalHostName() {
        let resolved = LunaMeshNodeIdentityPolicy.resolveNodeDisplayNameForRegistration(
            isLoopback: true,
            serverReportedName: nil,
            existingDisplayName: "我的电脑",
            localClientHostName: "Mac mini",
            remoteHostFromURL: "127.0.0.1"
        )
        #expect(resolved == "Mac mini")
    }

    @Test("探测 /api/capabilities 返回服务端真实 nodeName 时自动纠偏错标名 mbp 与占位名")
    func capabilitiesAutoHealsWrongNodeDisplayName() {
        let healedFromMbp = LunaMeshNodeIdentityPolicy.reconciledDisplayNameFromCapabilities(
            currentDisplayName: "mbp",
            capabilitiesNodeName: "Mac mini"
        )
        #expect(healedFromMbp == "Mac mini")

        let healedHomeServer = LunaMeshNodeIdentityPolicy.reconciledDisplayNameFromCapabilities(
            currentDisplayName: "远程服务器",
            capabilitiesNodeName: "家庭服务器"
        )
        #expect(healedHomeServer == "家庭服务器")

        let ignoredLoopback = LunaMeshNodeIdentityPolicy.reconciledDisplayNameFromCapabilities(
            currentDisplayName: "Mac mini",
            capabilitiesNodeName: "127.0.0.1"
        )
        #expect(ignoredLoopback == nil)
    }

    @Test("兼容解析 /api/capabilities 多种节点名与平台字段")
    func extractsNodeNameAndPlatformFromCapabilitiesDict() {
        let topLevel = LunaMeshNodeIdentityPolicy.extractCapabilitiesIdentity(from: [
            "nodeName": "家庭服务器",
            "platform": "linux",
        ])
        #expect(topLevel.nodeName == "家庭服务器")
        #expect(topLevel.platform == "linux")

        let nested = LunaMeshNodeIdentityPolicy.extractCapabilitiesIdentity(from: [
            "directConnect": [
                "hostName": "Mac mini",
                "os": "darwin",
            ]
        ])
        #expect(nested.nodeName == "Mac mini")
        #expect(nested.platform == "macos")
    }

    @Test("设备标签统一格式化为 @设备名，不重复叠加 @@")
    func formatsDeviceTagWithSingleAtPrefix() {
        #expect(LunaMeshNodeIdentityPolicy.formattedDeviceTag("Mac mini") == "@Mac mini")
        #expect(LunaMeshNodeIdentityPolicy.formattedDeviceTag("家庭服务器") == "@家庭服务器")
        #expect(LunaMeshNodeIdentityPolicy.formattedDeviceTag("@Mac mini") == "@Mac mini")
        #expect(LunaMeshNodeIdentityPolicy.formattedDeviceTag("   ") == "")
    }
}
