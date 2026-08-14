import Foundation
import Testing
@testable import AgentHUD

@Suite(.serialized)
struct SocketServerTests {
    private final class LockedList:  Sendable {
        let lock = NSLock()
        nonisolated(unsafe) var items: [String] = []
        func appendLocked(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    }

    private final class LockedEvents:  Sendable {
        let lock = NSLock()
        nonisolated(unsafe) var items: [SocketServer.ConnectionEvent] = []
        func appendLocked(_ e: SocketServer.ConnectionEvent) { lock.lock(); items.append(e); lock.unlock() }
        func snapshot() -> [SocketServer.ConnectionEvent] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private final class LockedPairs:  Sendable {
        let lock = NSLock()
        nonisolated(unsafe) var items: [(SocketServer.ConnectionID, String)] = []
        func appendLocked(_ p: (SocketServer.ConnectionID, String)) { lock.lock(); items.append(p); lock.unlock() }
        func snapshot() -> [(SocketServer.ConnectionID, String)] { lock.lock(); defer { lock.unlock() }; return items }
    }



    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahud-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private func socketURL(in base: URL) -> URL {
        AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock")
    }

    private func helloMessage() -> IPCMessage {
        IPCMessage(version: 1, id: "hello-id-1",
                   timestamp: Date(timeIntervalSince1970: 1_728_000_000),
                   agent: "test-agent", sessionId: nil, type: .hello,
                   payload: .hello(HelloPayload(clientId: "c1", pid: 99, agentVersion: "1.0.0")))
    }

    private func sessionMessage(id: String) -> IPCMessage {
        IPCMessage(version: 1, id: id,
                   timestamp: Date(timeIntervalSince1970: 1_728_000_001),
                   agent: "test-agent", sessionId: "ses_\(id)",
                   type: .sessionStarted,
                   payload: .sessionStarted(SessionStartedPayload(projectPath: "/tmp", displayName: "proj")))
    }

    private func server(socketPath: String,
                        handler: @escaping @Sendable (SocketServer.ConnectionID, IPCMessage) -> Void = { _, _ in },
                        events: @escaping @Sendable (SocketServer.ConnectionEvent) -> Void = { _ in }) -> SocketServer {
        SocketServer(socketPath: socketPath, onMessage: handler, onConnectionChange: events)
    }

    @Test func rejectsOversizedSocketPath() throws {
        let longPadding = String(repeating: "a", count: 100)
        let longPath = "/tmp/\(longPadding)/AgentHUD/agent-hud.sock"
        let server = server(socketPath: longPath)
        #expect(throws: SocketServer.Error.invalidSocketPath(longPath)) {
            try server.start()
        }
    }

    @Test func handshakeHelloGetsHelloAck() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        let server = server(socketPath: path)
        try server.start()
        defer { server.stop() }

        let client = try TestClient.connect(to: path)
        defer { client.close() }
        client.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        let reply = try client.readLine()
        let ack = try IPCMessage.decode(Data((reply ?? "").utf8))
        #expect(ack.type == .helloAck)
        guard case .helloAck(let payload) = ack.payload else {
            Issue.record("expected helloAck payload"); return
        }
        #expect(payload.serverVersion == "0.1.0")
    }

    @Test func staleSocketFileIsReclaimed() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("dead socket remnant".utf8).write(to: URL(fileURLWithPath: path))

        let server = server(socketPath: path)
        try server.start()
        defer { server.stop() }
        #expect(FileManager.default.fileExists(atPath: path))

        let client = try TestClient.connect(to: path)
        defer { client.close() }
        client.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        let reply = try client.readLine()
        let ack = try IPCMessage.decode(Data((reply ?? "").utf8))
        #expect(ack.type == .helloAck)
    }

    @Test func liveSocketIsNeverDeleted() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        let serverA = server(socketPath: path)
        try serverA.start()
        defer { serverA.stop() }

        let serverB = server(socketPath: path)
        do {
            try serverB.start()
            Issue.record("second server on live socket should have failed")
        } catch let e as SocketServer.Error {
            guard case .liveSocketInUse = e else { Issue.record("wrong error: \(e)"); return }
        } catch { Issue.record("unexpected error type") }
        serverB.stop()

        #expect(FileManager.default.fileExists(atPath: path))
        let client = try TestClient.connect(to: path)
        defer { client.close() }
        client.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        guard let reply = try client.readLine() else {
            Issue.record("expected reply from hello message")
            return
        }
        #expect(try IPCMessage.decode(Data(reply.utf8)).type == .helloAck)
    }

    @Test func perConnectionIsolation() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path

        let received = LockedPairs()
        let server = server(socketPath: path) { id, message in
            received.appendLocked((id, message.id))
        }
        try server.start()
        defer { server.stop() }

        let client1 = try TestClient.connect(to: path)
        let client2 = try TestClient.connect(to: path)
        defer { client1.close(); client2.close() }

        client1.send(line: String(decoding: try IPCMessage.encode(sessionMessage(id: "m-1")), as: UTF8.self))
        client2.send(line: String(decoding: try IPCMessage.encode(sessionMessage(id: "m-2")), as: UTF8.self))

        guard let reply1 = try client1.readLine(),
              let reply2 = try client2.readLine() else {
            Issue.record("expected replies from client1 and client2")
            return
        }
        let ack1 = try IPCMessage.decode(Data(reply1.utf8))
        let ack2 = try IPCMessage.decode(Data(reply2.utf8))
        #expect(ack1.type == .ack)
        #expect(ack2.type == .ack)
        guard case .ack(let p1) = ack1.payload, case .ack(let p2) = ack2.payload else {
            Issue.record("expected ack payloads"); return
        }
        #expect(p1.messageId == "m-1")
        #expect(p2.messageId == "m-2")
        #expect(p1.success && p2.success)

        let snapshot = received.snapshot()
        let ids = Set(snapshot.map(\.1))
        #expect(ids == ["m-1", "m-2"])
        let connectionIDs = Set(snapshot.map(\.0))
        #expect(connectionIDs.count == 2)
    }

    @Test func cleanShutdownClosesClientsAndRemovesSocket() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        let server = server(socketPath: path)
        try server.start()

        let client = try TestClient.connect(to: path)
        client.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        #expect(try client.readLine() != nil)

        server.stop()
        #expect(try client.readLine() == nil)
        #expect(!FileManager.default.fileExists(atPath: path))
        server.stop()
    }

    @Test func versionMismatchClosesConnection() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        let server = server(socketPath: path)
        try server.start()
        defer { server.stop() }

        let client = try TestClient.connect(to: path)
        defer { client.close() }
        let badLine = #"{"version":2,"id":"v2","type":"hello","timestamp":"2026-08-11T00:00:00Z","agent":"a","payload":{"clientId":"c","pid":1,"agentVersion":"1"}}"#
        client.send(line: badLine)
        #expect(try client.readLine() == nil)
    }

    @Test func decodeErrorGetsNackAndConnectionSurvives() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        let server = server(socketPath: path)
        try server.start()
        defer { server.stop() }

        let client = try TestClient.connect(to: path)
        defer { client.close() }
        let badLine = #"{"version":1,"id":"bad-id-1","type":"bogus","timestamp":"2026-08-11T00:00:00Z","agent":"a","payload":{}}"#
        client.send(line: badLine)
        let nack = try IPCMessage.decode(Data((try client.readLine() ?? "").utf8))
        #expect(nack.type == .ack)
        guard case .ack(let payload) = nack.payload else {
            Issue.record("expected ack payload"); return
        }
        #expect(payload.messageId == "bad-id-1")
        #expect(payload.success == false)
        #expect(payload.error != nil)

        client.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        let ack = try IPCMessage.decode(Data((try client.readLine() ?? "").utf8))
        #expect(ack.type == .helloAck)
    }

    @Test func oversizedLineClosesConnection() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path
        let server = server(socketPath: path)
        try server.start()
        defer { server.stop() }

        let client = try TestClient.connect(to: path)
        defer { client.close() }
        client.send(line: String(repeating: "a", count: 64 * 1024 + 1))
        #expect(try client.readLine() == nil)
    }

    @Test func connectionChangeEventsFired() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path

        let events = LockedEvents()
        let server = server(socketPath: path, events: { e in
            events.appendLocked(e)
        })
        try server.start()

        var client: TestClient?
        client = try TestClient.connect(to: path)
        client!.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        _ = try client!.readLine()
        server.stop()
        client!.close()

        let snapshot = events.snapshot()
        #expect(snapshot.contains { if case .connected = $0 { return true }; return false })
        #expect(snapshot.contains { if case .disconnected = $0 { return true }; return false })
    }

    @Test func sendMessageToConnection() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path

        let events = LockedEvents()
        let server = server(socketPath: path, events: { e in
            if case .connected = e {
                events.appendLocked(e)
            }
        })
        try server.start()
        defer { server.stop() }

        let client = try TestClient.connect(to: path)
        defer { client.close() }

        client.send(line: String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self))
        _ = try client.readLine()

        guard let first = events.snapshot().first, case .connected(let id) = first else {
            Issue.record("no connection id"); return
        }

        let customMsg = IPCMessage(
            version: 1, id: "outgoing-1", timestamp: Date(), agent: "agenthud",
            sessionId: "ses_1", type: .permissionResolve,
            payload: .permissionResolve(PermissionResolvePayload(permissionId: "per_1", decision: .approve))
        )
        server.send(connectionID: id, message: customMsg)

        let receivedLine = try client.readLine()
        #expect(receivedLine != nil)
        let receivedMsg = try IPCMessage.decode(Data((receivedLine ?? "").utf8))
        #expect(receivedMsg.id == "outgoing-1")
        #expect(receivedMsg.type == .permissionResolve)
    }

    @Test func clientDisconnectDuringServerAckDoesNotCrashWithSIGPIPE() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = socketURL(in: base).path

        let server = server(socketPath: path)
        try server.start()
        defer { server.stop() }

        // Connect client, send multiple messages, and immediately close socket while server writes ACKs
        let client = try TestClient.connect(to: path)
        let hello = String(decoding: try IPCMessage.encode(helloMessage()), as: UTF8.self)
        let session = String(decoding: try IPCMessage.encode(sessionMessage(id: "pipe-test")), as: UTF8.self)

        client.send(line: hello)
        client.send(line: session)
        client.close()

        Thread.sleep(forTimeInterval: 0.1)

        // Connect a second client to verify server is completely healthy and unaffected
        let client2 = try TestClient.connect(to: path)
        defer { client2.close() }
        client2.send(line: hello)
        let reply = try client2.readLine()
        #expect(reply != nil)
    }
}