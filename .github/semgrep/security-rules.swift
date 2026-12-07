import Foundation

func unsafeSwiftExamples(url: URL, token: String, baseDir: URL) -> (URLRequest, URL, URL) {
    var req = URLRequest(url: url)
    // ruleid: luna-swift-direct-bearer-header
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

    // ruleid: luna-swift-path-traversal-dotdot
    let p1 = baseDir.appendingPathComponent("../secret.json")

    // ruleid: luna-swift-path-traversal-dotdot
    let p2 = baseDir.appendingPathComponent(url.path)

    return (req, p1, p2)
}

func safeSwiftExamples(baseDir: URL) -> URL {
    // ok: luna-swift-path-traversal-dotdot
    return baseDir.appendingPathComponent("meta.json")
}
