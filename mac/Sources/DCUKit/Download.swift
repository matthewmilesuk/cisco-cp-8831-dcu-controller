import Foundation

/// Fetches one thing over the web, up to a size, going only where it's allowed
enum Download {
    struct TooBig: Error {}
    struct Reply { var status: Int; var data: Data; var from: URL }

    private final class Follower: NSObject, URLSessionTaskDelegate {
        let isAllowed: @Sendable (URL) -> Bool
        init(_ isAllowed: @escaping @Sendable (URL) -> Bool) { self.isAllowed = isAllowed }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
            newRequest.url.map(isAllowed) == true ? newRequest : nil
        }
    }

    /// Being sent somewhere that isn't allowed comes back as a reply of 300 to 399
    static func get(_ url: URL, limit: Int, seconds: Double = 60, isAllowed: @escaping @Sendable (URL) -> Bool) async throws -> Reply {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = seconds
        configuration.httpAdditionalHeaders = ["User-Agent": "Softkey"]
        let session = URLSession(configuration: configuration, delegate: Follower(isAllowed), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, reply) = try await session.bytes(from: url)
        guard let reply = reply as? HTTPURLResponse, let from = reply.url else { throw URLError(.badServerResponse) }
        guard reply.statusCode == 200 else { return Reply(status: reply.statusCode, data: Data(), from: from) }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw TooBig() }
        }
        return Reply(status: 200, data: data, from: from)
    }
}
