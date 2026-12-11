#if !SWIFT_PACKAGE && os(iOS)
import Foundation
import Network
import XCTest

/// An HTTP origin owned by the test. Only complete request headers count as requests.
final class LocalPageFixture: @unchecked Sendable {
    typealias Response = (mime: String, body: Data)
    static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG1sAAAAASUVORK5CYII=")!

    private let listener: NWListener
    private let queue = DispatchQueue(label: "XenonTests.LocalPage")
    private let lock = NSLock()
    private var requests: [String: Int] = [:]

    init(respond: @escaping @Sendable (String) -> Response) throws {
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
        guard XCTWaiter.wait(for: [ready], timeout: 15) == .completed else {
            listener.cancel()
            throw URLError(.cannotConnectToHost)
        }
    }

    deinit { listener.cancel() }

    func url(_ path: String = "/") throws -> URL {
        let port = try XCTUnwrap(listener.port)
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)\(path)"))
    }

    func count(_ path: String) -> Int { lock.withLock { requests[path, default: 0] } }

    private func receive(_ connection: NWConnection, header: Data, respond: @escaping @Sendable (String) -> Response) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] chunk, _, complete, _ in
            guard let self, let chunk else { return connection.cancel() }
            let received = header + chunk
            guard received.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if complete || received.count > 16_384 { connection.cancel() }
                else { receive(connection, header: received, respond: respond) }
                return
            }
            let fields = String(decoding: received, as: UTF8.self).split(separator: " ", maxSplits: 2)
            guard fields.count == 3 else { return connection.cancel() }
            let path = String(fields[1])
            lock.withLock { requests[path, default: 0] += 1 }
            let reply = respond(path)
            let head = "HTTP/1.1 200 OK\r\nContent-Type: \(reply.mime)\r\nContent-Length: \(reply.body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + reply.body, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
#endif
