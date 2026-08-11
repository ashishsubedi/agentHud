import Foundation
import SwiftUI
import Testing
@testable import AgentHUD

@MainActor
struct HUDViewTests {
    @Test func hudViewCanBeInstantiatedWithEmptyStore() {
        let store = SessionStore()
        let view = HUDView(store: store)
        #expect(view.store.sessions.isEmpty)
        #expect(view.store.permissions.isEmpty)
    }

    @Test func sessionListOrdersPendingPermissionSessionsFirst() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "agentHud"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "scripts"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m3", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .permissionRequested,
                       payload: .permissionRequested(PermissionRequestedPayload(
                           permissionId: "per1", tool: "bash", description: "test", command: "ls", workingDirectory: "/p"))),
            connectionID: 1
        )

        let view = HUDView(store: store)
        #expect(view.orderedSessions.map(\.displayName) == ["scripts", "agentHud"])
    }

    @Test func sessionListKeepsInsertionOrderWhenNoPendingPermissions() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "agentHud"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "scripts"))),
            connectionID: 1
        )

        let view = HUDView(store: store)
        #expect(view.orderedSessions.map(\.displayName) == ["agentHud", "scripts"])
    }

    @Test func sessionListOrdersMultiplePendingSessionsByPermissionArrival() {
        let store = SessionStore()
        for (sid, name) in [("s1", "first"), ("s2", "second"), ("s3", "third")] {
            store.handleMessage(
                IPCMessage(version: 1, id: "m\(sid)", timestamp: Date(), agent: "opencode", sessionId: sid,
                           type: .sessionStarted,
                           payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: name))),
                connectionID: 1
            )
        }
        store.handleMessage(
            IPCMessage(version: 1, id: "mp1", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .permissionRequested,
                       payload: .permissionRequested(PermissionRequestedPayload(
                           permissionId: "per2", tool: "bash", description: "test", command: "ls", workingDirectory: "/p"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "mp2", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .permissionRequested,
                       payload: .permissionRequested(PermissionRequestedPayload(
                           permissionId: "per1", tool: "bash", description: "test", command: "ls", workingDirectory: "/p"))),
            connectionID: 1
        )

        let view = HUDView(store: store)
        #expect(view.orderedSessions.map(\.displayName) == ["second", "first", "third"])
    }

    @Test func hudViewResolvesPermissionViaStore() {
        let store = SessionStore()
        let requestMessage = IPCMessage(
            version: 1,
            id: "msg1",
            timestamp: Date(),
            agent: "opencode",
            sessionId: "ses1",
            type: .permissionRequested,
            payload: .permissionRequested(
                PermissionRequestedPayload(
                    permissionId: "per1",
                    tool: "bash",
                    description: "test",
                    command: "ls",
                    workingDirectory: nil
                )
            )
        )
        store.handleMessage(requestMessage, connectionID: 100)
        #expect(store.permissions["per1"]?.state == .pending)

        let resolveMessage = IPCMessage(
            version: 1,
            id: "msg2",
            timestamp: Date(),
            agent: "agenthud",
            sessionId: "ses1",
            type: .permissionResolve,
            payload: .permissionResolve(
                PermissionResolvePayload(permissionId: "per1", decision: .approve)
            )
        )
        store.handleMessage(resolveMessage, connectionID: 100)
        #expect(store.permissions["per1"]?.state == .approved)
    }
}
