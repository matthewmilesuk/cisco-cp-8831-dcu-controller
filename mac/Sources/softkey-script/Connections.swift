import Foundation
import Network

struct Refusal: Error { let text: String; init(_ text: String) { self.text = text } }

/// The only way out for a script. It can reach the hosts its plugin.json lists and nowhere else, even when a web server sends it on.
final class Connections: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias Done = (Result<[Any], Refusal>) -> Void
    static let longestReply = 256 << 10
    static let atOnce = 4

    private let allowed: Set<String>
    private let queue: DispatchQueue
    private var session: URLSession!
    private var fetches: [Int: Fetch] = [:]
    private var running = 0
    private let onTooMany: () -> Void
    var isBusy: Bool { running > 0 }

    private struct Fetch { var data = Data(); var refusal: String?; var headers: [String: String]; let done: Done }

    init(hosts: [String], settings: [String: String], queue: DispatchQueue, onTooMany: @escaping () -> Void) {
        self.onTooMany = onTooMany
        allowed = Set(hosts.compactMap { Self.host(in: $0.hasPrefix("setting:") ? settings[String($0.dropFirst(8))] ?? "" : $0) })
        self.queue = queue
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = Self.atOnce
        let delegates = OperationQueue()
        delegates.maxConcurrentOperationCount = 1
        delegates.underlyingQueue = queue
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegates)
    }

    /// The host in "nas.local", "nas.local:8080" or "http://nas.local:8080/path", always written the same way
    static func host(in text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            if text.filter({ $0 == ":" }).count > 1, !text.hasPrefix("[") { text = "[\(text)]" }     // IPv6
            text = "http://" + text
        }
        return URL(string: text).flatMap(host(of:))
    }

    static func host(of url: URL) -> String? {
        guard var host = url.host(percentEncoded: true)?.lowercased(), !host.contains("%"), !host.hasPrefix("-") else { return nil }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".") { host.removeLast() }
        return host.isEmpty ? nil : host
    }

    private func origin(_ url: URL?) -> [String?] {
        let scheme = url?.scheme?.lowercased()
        return [scheme, url.flatMap(Self.host(of:)), String(url?.port ?? (scheme == "https" ? 443 : 80))]
    }

    private func refusal(for url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased()), let host = Self.host(of: url) else { return "Only http and https addresses work" }
        return allowed.contains(host) ? nil : "\(host) is not one of this plugin's hosts"
    }

    /// Counts it as one of the four, from the moment it is asked for
    private func counted(_ done: @escaping Done) -> Done {
        running += 1
        if running > Self.atOnce { onTooMany() }
        return { [self] result in
            running -= 1
            done(result)
        }
    }
    private func later(_ work: @escaping () -> Void) { queue.async(execute: work) }      // never while the script is running

    // MARK: http

    private struct Options: Decodable { var method: String; var headers: [String: String]; var body: String?; var timeout: Double }

    func http(_ address: String, options: String, done: @escaping Done) {
        let done = counted(done)
        let url = URL(string: address)
        if let refusal = refusal(for: url) { return later { done(.failure(Refusal(refusal))) } }
        guard let url, let options = try? JSONDecoder().decode(Options.self, from: Data(options.utf8)),
              options.method.allSatisfy({ $0.isASCII && $0.isLetter }) else { return later { done(.failure(Refusal("That request is not right"))) } }
        var request = URLRequest(url: url)
        request.httpMethod = options.method.uppercased()
        request.httpBody = options.body.map { Data($0.utf8) }
        for (name, value) in options.headers where name.lowercased() != "host" { request.setValue(value, forHTTPHeaderField: name) }
        let seconds = min(max(options.timeout, 0.1), 60)
        request.timeoutInterval = seconds
        let task = session.dataTask(with: request)
        fetches[task.taskIdentifier] = Fetch(headers: options.headers.filter { $0.key.lowercased() != "host" }, done: done)
        task.resume()
        queue.asyncAfter(deadline: .now() + seconds) { [self] in stop(task, "No answer in time") }
    }

    private func stop(_ task: URLSessionTask, _ why: String) {
        guard fetches[task.taskIdentifier] != nil else { return }
        if fetches[task.taskIdentifier]?.refusal == nil { fetches[task.taskIdentifier]?.refusal = why }
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let from = response.url, to = newRequest.url
        var refusal = refusal(for: to)
        if from?.scheme?.lowercased() == "https", to?.scheme?.lowercased() != "https" { refusal = refusal ?? "It was sent from a secure address to one that is not" }
        if let refusal {
            completionHandler(nil)
            return stop(task, refusal)
        }
        var request = newRequest
        // A key is only for the place it was meant for, and stays dropped if it is sent back
        let secret = ["authorization", "cookie", "x-api-key"]
        var headers = fetches[task.taskIdentifier]?.headers ?? [:]
        if origin(from) != origin(to) { headers = headers.filter { !secret.contains($0.key.lowercased()) } }
        fetches[task.taskIdentifier]?.headers = headers
        for name in secret { request.setValue(nil, forHTTPHeaderField: name) }
        let hasBody = request.httpMethod == task.originalRequest?.httpMethod     // a POST can become a GET, without its body
        for (name, value) in headers where hasBody || name.lowercased() != "content-type" { request.setValue(value, forHTTPHeaderField: name) }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        fetches[dataTask.taskIdentifier]?.data.append(data)
        if fetches[dataTask.taskIdentifier]?.data.count ?? 0 > Self.longestReply { stop(dataTask, "The reply was over 256 KB") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let fetch = fetches.removeValue(forKey: task.taskIdentifier) else { return }
        guard fetch.refusal == nil, error == nil, let response = task.response as? HTTPURLResponse else {
            return fetch.done(.failure(Refusal(fetch.refusal ?? error.map(Self.words) ?? "No reply")))
        }
        let headers = Dictionary(response.allHeaderFields.map { ("\($0)".lowercased(), "\($1)") }) { $1 }
        fetch.done(.success([response.statusCode, headers, String(decoding: fetch.data, as: UTF8.self)]))
    }

    /// A plugin may show these, so they are short, and the same on every kind of computer
    private static func words(_ error: any Error) -> String {
        switch (error as? URLError)?.code {
        case .timedOut: "No answer in time"
        case .cannotFindHost, .dnsLookupFailed: "Name not found"
        case .cannotConnectToHost: "Refused the connection"
        case .notConnectedToInternet: "No way to reach it"
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .secureConnectionFailed: "Its certificate is not trusted here"
        default: error.localizedDescription
        }
    }

    // MARK: Is it there?

    private func checked(_ host: String) -> Result<String, Refusal> {
        guard let host = Self.host(in: host) else { return .failure(Refusal("That is not a host")) }
        return allowed.contains(host) ? .success(host) : .failure(Refusal("\(host) is not one of this plugin's hosts"))
    }

    func connect(_ name: String, port: Double, seconds: Double, done: @escaping Done) {
        let done = counted(done)
        guard case .success(let host) = checked(name) else { return later { [self] in if case .failure(let why) = checked(name) { done(.failure(why)) } } }
        guard port.isFinite, port >= 1, port <= 65535, let port = NWEndpoint.Port(rawValue: UInt16(port)) else { return later { done(.failure(Refusal("The port must be 1 to 65535"))) } }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        var finished = false
        func finish(_ worked: Bool) {
            guard !finished else { return }
            finished = true
            connection.cancel()
            done(.success([worked]))
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .waiting: finish(false)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + min(max(seconds, 0.1), 60)) { finish(false) }
    }

    func ping(_ name: String, seconds: Double, done: @escaping Done) {
        let done = counted(done)
        guard case .success(let host) = checked(name) else { return later { [self] in if case .failure(let why) = checked(name) { done(.failure(why)) } } }
        // The Mac's own ping, as an ordinary app can't easily send one
        let process = Process()
        process.executableURL = URL(filePath: host.contains(":") ? "/sbin/ping6" : "/sbin/ping")
        process.arguments = ["-c", "1", host]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [self] ended in later { done(.success([ended.terminationStatus == 0 && ended.terminationReason == .exit])) } }
        do { try process.run() } catch { return later { done(.failure(Refusal("ping could not be started"))) } }
        queue.asyncAfter(deadline: .now() + min(max(seconds, 0.1), 60)) { if process.isRunning { process.terminate() } }
    }
}
