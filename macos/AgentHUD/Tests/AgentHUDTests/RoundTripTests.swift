import Foundation
import Testing
@testable import AgentHUD

@Suite(.serialized)
@MainActor
struct RoundTripTests {
    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahud-rt-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    @Test func completePermissionApproveRoundTrip() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store)
        try coordinator.start()
        defer { coordinator.stop() }

        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }

        // 1. Handshake
        let hello = IPCMessage(
            version: 1, id: "h-1", timestamp: Date(), agent: "opencode",
            sessionId: nil, type: .hello,
            payload: .hello(HelloPayload(clientId: "client-1", pid: 100, agentVersion: "1.0"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(hello), as: UTF8.self))
        let helloAckLine = try client.readLine()
        #expect(helloAckLine != nil)

        // 2. session.started
        let startMsg = IPCMessage(
            version: 1, id: "s-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_rt1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path/to/rt", displayName: "rt-proj"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(startMsg), as: UTF8.self))
        let ack1Line = try client.readLine()
        #expect(ack1Line != nil)

        // 3. permission.requested
        let permMsg = IPCMessage(
            version: 1, id: "p-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_rt1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_rt1", tool: "bash", command: "echo roundtrip"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(permMsg), as: UTF8.self))
        let ack2Line = try client.readLine()
        #expect(ack2Line != nil)

        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(store.sessions["ses_rt1"] != nil)
        #expect(store.permissions["per_rt1"]?.state == .pending)
        #expect(store.statusIconName == "exclamationmark.shield.fill")

        // 4. Resolve permission via coordinator (Approve)
        coordinator.resolvePermission(id: "per_rt1", decision: .approve)
        #expect(store.permissions["per_rt1"]?.state == .approved)

        // 5. Verify agent client receives permission.resolve over socket
        let resolveLine = try client.readLine()
        #expect(resolveLine != nil)
        let resolveMsg = try IPCMessage.decode(Data((resolveLine ?? "").utf8))
        #expect(resolveMsg.type == .permissionResolve)
        if case .permissionResolve(let payload) = resolveMsg.payload {
            #expect(payload.permissionId == "per_rt1")
            #expect(payload.decision == .approve)
        } else {
            Issue.record("Expected permissionResolve payload")
        }
    }

    @Test func completePermissionDenyRoundTrip() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store)
        try coordinator.start()
        defer { coordinator.stop() }

        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }

        let hello = IPCMessage(
            version: 1, id: "h-2", timestamp: Date(), agent: "opencode",
            sessionId: nil, type: .hello,
            payload: .hello(HelloPayload(clientId: "client-2", pid: 101, agentVersion: "1.0"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(hello), as: UTF8.self))
        _ = try client.readLine()

        let startMsg = IPCMessage(
            version: 1, id: "s-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_rt2", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path/to/rt", displayName: "rt-proj"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(startMsg), as: UTF8.self))
        _ = try client.readLine()

        let permMsg = IPCMessage(
            version: 1, id: "p-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_rt2", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_rt2", tool: "bash", command: "rm -rf /"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(permMsg), as: UTF8.self))
        _ = try client.readLine()

        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(store.permissions["per_rt2"]?.state == .pending)

        // Resolve permission via coordinator (Deny)
        coordinator.resolvePermission(id: "per_rt2", decision: .deny)
        #expect(store.permissions["per_rt2"]?.state == .denied)

        // ponytail: flaky under parallel suite load — resolveLine has come
        // back nil once (resolve write raced store resolution). Upgrade:
        // await coordinator delivery (async send) or poll until resolve
        // arrives instead of single readLine.
        let resolveLine = try client.readLine()
        #expect(resolveLine != nil)
        let resolveMsg = try IPCMessage.decode(Data((resolveLine ?? "").utf8))
        #expect(resolveMsg.type == .permissionResolve)
        if case .permissionResolve(let payload) = resolveMsg.payload {
            #expect(payload.permissionId == "per_rt2")
            #expect(payload.decision == .deny)
        } else {
            Issue.record("Expected permissionResolve payload")
        }
    }
}
