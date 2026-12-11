import Foundation
import LunaConnectKit

extension LunaEndpointRouter {
    /// 收集全部已启用 Mesh 多节点的直连自签证书指纹（仅局域网与 IPv6 字面量直连，relay 域名绝不入表）。
    static func meshDirectPinSpecs(from config: LunaAgentConfigFile) -> [LunaPairEndpointSpec] {
        var specs: [LunaPairEndpointSpec] = []
        for node in config.mesh.enabledNodes {
            let defaults = node.toDirectEndpointDefaults()
            for ep in defaults.endpoints where ep.tier == .lan || ep.tier == .ipv6Literal {
                specs.append(ep.toPairEndpointSpec())
            }
        }
        return specs
    }
}
