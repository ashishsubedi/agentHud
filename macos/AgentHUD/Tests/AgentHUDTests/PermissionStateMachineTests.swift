import Foundation
import Testing
@testable import AgentHUD

@MainActor
struct PermissionStateMachineTests {
    @Test func validTransitionsFromPending() {
        var req = PermissionRequest(
            permissionId: "per_1", sessionId: "ses_1", tool: "bash",
            command: "ls", state: .pending, connectionID: 1
        )
        #expect(req.state == .pending)

        req.state = .approved
        #expect(req.state == .approved)
    }

    @Test func cannotTransitionFromTerminalState() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "m-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg = IPCMessage(
            version: 1, id: "m-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", command: "ls"))
        )
        store.handleMessage(permMsg, connectionID: 1)

        // Approve first
        let resolve1 = IPCMessage(
            version: 1, id: "m-3", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionResolve,
            payload: .permissionResolve(PermissionResolvePayload(permissionId: "per_1", decision: .approve))
        )
        store.handleMessage(resolve1, connectionID: 1)
        #expect(store.permissions["per_1"]?.state == .approved)

        // Attempt to deny already approved permission -> must be ignored (first wins)
        let resolve2 = IPCMessage(
            version: 1, id: "m-4", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionResolve,
            payload: .permissionResolve(PermissionResolvePayload(permissionId: "per_1", decision: .deny))
        )
        store.handleMessage(resolve2, connectionID: 1)
        #expect(store.permissions["per_1"]?.state == .approved)
    }

    @Test func resolvePermissionUpdatesPendingPermissionAndIgnoresTerminal() {
        let store = SessionStore()
        let permMsg = IPCMessage(
            version: 1, id: "m-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", command: "ls"))
        )
        store.handleMessage(permMsg, connectionID: 1)

        let resolved = store.resolvePermission(id: "per_1", decision: .approve)
        #expect(resolved?.state == .approved)
        #expect(store.permissions["per_1"]?.state == .approved)

        let second = store.resolvePermission(id: "per_1", decision: .deny)
        #expect(second == nil)
        #expect(store.permissions["per_1"]?.state == .approved)
    }

    @Test func resolvePermissionReturnsNilForNonExistent() {
        let store = SessionStore()
        #expect(store.resolvePermission(id: "nonexistent", decision: .approve) == nil)
    }

    @Test func alwaysResolvesToApproved() {
        let store = SessionStore()
        let permMsg = IPCMessage(
            version: 1, id: "m-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", command: "ls"))
        )
        store.handleMessage(permMsg, connectionID: 1)

        let resolved = store.resolvePermission(id: "per_1", decision: .always)
        #expect(resolved?.state == .approved)
        #expect(store.permissions["per_1"]?.state == .approved)

        let second = store.resolvePermission(id: "per_1", decision: .deny)
        #expect(second == nil)
        #expect(store.permissions["per_1"]?.state == .approved)
    }
}
