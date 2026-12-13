#if !SWIFT_PACKAGE && os(iOS)
import Foundation
import Network
import XCTest

/// An HTTP origin owned by the test. Records the method and body once a request is complete.
final class LocalPageFixture: @unchecked Sendable {
    typealias Response = (mime: String, body: Data)
    static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG1sAAAAASUVORK5CYII=")!

    private let truncateFirst: String?
    private let allowsCrossOrigin: Bool
    private var identifyingRequests = Set<String>()
    private let listener: NWListener
    private let queue = DispatchQueue(label: "XenonTests.LocalPage")
    private let lock = NSLock()
    private var requests: [String: [String]] = [:]
    private var awaitingResponse: [String: XCTestExpectation] = [:]

    init(timeout: TimeInterval = 15, truncateFirst: String? = nil, allowsCrossOrigin: Bool = false,
         respond: @escaping @Sendable (String) -> Response?) throws {
        self.truncateFirst = truncateFirst
        self.allowsCrossOrigin = allowsCrossOrigin
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = XCTestExpectation(description: "The loopback fixture is listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: queue)
            receive(connection, header: Data(), respond: respond)
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: timeout) == .completed else {
            listener.cancel()
            throw URLError(.cannotConnectToHost)
        }
    }

    deinit { listener.cancel() }

    func url(_ path: String = "/") throws -> URL {
        let port = try XCTUnwrap(listener.port)
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)\(path)"))
    }

    func sentCookieOrReferrer(_ path: String) -> Bool { lock.withLock { identifyingRequests.contains(path) } }

    func count(_ path: String) -> Int { submissions(path).count }

    func submissions(_ path: String) -> [String] { lock.withLock { requests[path, default: []] } }

    /// Register before navigation so even a fast loopback response is observed.
    func nextResponse(for path: String) -> XCTestExpectation {
        let sent = XCTestExpectation(description: "Local server finished responding to GET " + path)
        lock.withLock { awaitingResponse[path] = sent }
        return sent
    }

    private func receive(_ connection: NWConnection, header: Data, respond: @escaping @Sendable (String) -> Response?) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] chunk, _, complete, _ in
            guard let self, let chunk else { return connection.cancel() }
            let received = header + chunk
            let parts = String(decoding: received, as: UTF8.self).components(separatedBy: "\r\n\r\n")
            let length = parts[0].components(separatedBy: "\r\n").first {
                $0.lowercased().hasPrefix("content-length:")
            }.flatMap { Int($0.dropFirst("Content-Length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
            guard parts.count > 1, parts[1].utf8.count >= length else {
                if complete || received.count > 16_384 { connection.cancel() }
                else { receive(connection, header: received, respond: respond) }
                return
            }
            let fields = parts[0].split(separator: " ", maxSplits: 2)
            guard fields.count == 3 else { return connection.cancel() }
            let path = String(fields[1])
            let sent = lock.withLock {
                if parts[0].lowercased().components(separatedBy: "\r\n").contains(where: {
                    $0.hasPrefix("cookie:") || $0.hasPrefix("referer:")
                }) { identifyingRequests.insert(path) }
                requests[path, default: []].append("\(fields[0]) \(parts[1])")
                return awaitingResponse.removeValue(forKey: path)
            }
            guard let reply = respond(path) else {
                connection.cancel()
                sent?.fulfill()
                return
            }
            let cors = allowsCrossOrigin ? "Access-Control-Allow-Origin: *\r\n" : ""
            let head = "HTTP/1.1 200 OK\r\n\(cors)Content-Type: \(reply.mime)\r\nContent-Length: \(reply.body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            let truncated = path == truncateFirst && count(path) == 1
            let body = truncated ? reply.body.prefix(reply.body.count / 2) : reply.body
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { error in
                connection.cancel()
                if error == nil { sent?.fulfill() }
            })
        }
    }
}
#endif
