import Foundation
import LunaConnectKit
import LunaCore
import XCTest

final class LunaLoopbackHostPolicyTests: XCTestCase {
    func testLoopbackHostCanonicalCasesConsistentAcrossDelegates() {
        let loopbackInputs = [
            "127.0.0.1",
            " 127.0.0.1 ",
            "localhost",
            "LOCALHOST",
            "  LocalHost\n",
            "::1",
            "[::1]",
            "0:0:0:0:0:0:0:1",
            "[0:0:0:0:0:0:0:1]",
        ]
        for host in loopbackInputs {
            XCTAssertTrue(LunaSecureURLPolicy.isLoopbackHost(host), "expected loopback: \(host)")
            XCTAssertTrue(LunaMeshNodeProfile.isLoopbackHost(host), "mesh delegate mismatch: \(host)")
            XCTAssertTrue(LunaPairPayloadParser.isLoopbackHost(host), "pair parser delegate mismatch: \(host)")
        }
    }

    func testNonLoopbackHostsRejectedConsistently() {
        let nonLoopbackInputs = [
            "",
            "   ",
            "127.0.0.2",
            "198.51.100.10",
            "203.0.113.1",
            "mac.local",
            "localhost.localdomain",
            "example.com",
            "fe80::1",
            "2001:db8::1",
            "[2001:db8::1]",
        ]
        for host in nonLoopbackInputs {
            XCTAssertFalse(LunaSecureURLPolicy.isLoopbackHost(host), "unexpected loopback: \(host)")
            XCTAssertFalse(LunaMeshNodeProfile.isLoopbackHost(host), "mesh delegate mismatch: \(host)")
            XCTAssertFalse(LunaPairPayloadParser.isLoopbackHost(host), "pair parser delegate mismatch: \(host)")
        }
    }

    func testMacConnectionModeUsesLoopbackAuthority() {
        XCTAssertEqual(
            LunaMacConnectionModeResolver.resolveHostRelation(
                baseURL: "http://127.0.0.1:4199",
                isConfigured: true
            ),
            .localHost
        )
        XCTAssertEqual(
            LunaMacConnectionModeResolver.resolveHostRelation(
                baseURL: "http://[::1]:4199",
                isConfigured: true
            ),
            .localHost
        )
        XCTAssertEqual(
            LunaMacConnectionModeResolver.resolveHostRelation(
                baseURL: "http://mac.local:4199",
                isConfigured: true
            ),
            .remoteClient
        )
    }
}
