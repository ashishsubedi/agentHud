import Foundation
import Testing
@testable import AgentHUD

@MainActor
struct SessionStoreTests {
    @Test func sessionStartedCreatesSession() {
        let store = SessionStore()
        let msg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path/to/proj", displayName: "proj"))
        )
        store.handleMessage(msg, connectionID: 1)

        #expect(store.sessions.count == 1)
        let session = store.sessions["ses_1"]
        #expect(session != nil)
        #expect(session?.displayName == "proj")
        #expect(session?.projectPath == "/path/to/proj")
        #expect(session?.status == .idle)
        #expect(session?.connectionID == 1)
    }

    @Test func sessionUpdatedUpdatesStatusAndTool() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let updateMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionUpdated,
            payload: .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "bash"))
        )
        store.handleMessage(updateMsg, connectionID: 1)

        let session = store.sessions["ses_1"]
        #expect(session?.status == .working)
        #expect(session?.currentTool == "bash")
    }

    @Test func sessionEndedRemovesSessionAndCancelsPendingPermissions() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test", command: "ls", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg, connectionID: 1)
        #expect(store.permissions["per_1"]?.state == .pending)

        let endMsg = IPCMessage(
            version: 1, id: "msg-3", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionEnded,
            payload: .sessionEnded
        )
        store.handleMessage(endMsg, connectionID: 1)

        #expect(store.sessions["ses_1"] == nil)
        #expect(store.permissions["per_1"]?.state == .cancelled)
    }

    @Test func duplicatePermissionIdIgnored() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg1 = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test 1", command: "cmd 1", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg1, connectionID: 1)

        let permMsg2 = IPCMessage(
            version: 1, id: "msg-3", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test 2", command: "cmd 2", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg2, connectionID: 1)

        #expect(store.permissions["per_1"]?.description == "test 1")
    }

    @Test func connectionDisconnectedExpiresPermissionsAndRemovesSessions() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test", command: "ls", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg, connectionID: 1)

        store.handleConnectionDisconnected(connectionID: 1)

        #expect(store.sessions["ses_1"] == nil)
        #expect(store.permissions["per_1"]?.state == .expired)
    }

    @Test func statusIconNameReflectsState() {
        let store = SessionStore()
        #expect(store.statusIconName == "shield")

        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)
        #expect(store.statusIconName == "shield.fill")

        let permMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test", command: "ls", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg, connectionID: 1)
        #expect(store.statusIconName == "exclamationmark.shield.fill")
    }
}
