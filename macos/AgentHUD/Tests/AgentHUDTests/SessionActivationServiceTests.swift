import Foundation
import Testing
@testable import AgentHUD

struct SessionActivationServiceTests {
    private func session(pid: Int32?) -> AgentSession {
        AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "proj",
            projectPath: "/p",
            status: .working,
            connectionID: 1,
            activationContext: pid.map { SessionActivationContext(application: "Ghostty", pid: $0) }
        )
    }

    @Test func missingContextThrowsNoContext() {
        let service = NSRunningApplicationActivationService()
        #expect(throws: SessionActivationError.noContext) {
            try service.activate(session: session(pid: nil))
        }
    }

    @Test func stalePidThrowsProcessNotFound() {
        let service = NSRunningApplicationActivationService(
            lookup: { _ in nil },
            lookupByName: { _ in nil }
        )
        let s = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "proj", projectPath: "/p",
            status: .working, connectionID: 1,
            activationContext: SessionActivationContext(application: "NonExistentApp", pid: Int32.max - 1)
        )
        #expect(throws: SessionActivationError.processNotFound) {
            try service.activate(session: s)
        }
    }

    @Test func pidOwnedByDifferentAppThrowsPidMismatch() {
        let service = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "iTerm2", pid: pid) },
            activateApp: { _ in }
        )
        #expect(throws: SessionActivationError.pidMismatch) {
            try service.activate(session: session(pid: 4242))
        }
    }

    @Test func pidOwnedByDifferentAppNeverActivates() {
        var activated: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Terminal", pid: pid) },
            activateApp: { activated.append($0) }
        )
        try? service.activate(session: session(pid: 4242))
        #expect(activated.isEmpty)
    }

    @Test func matchingAppActivates() throws {
        var activated: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "ghostty", pid: pid) },
            activateApp: { activated.append($0) }
        )
        try service.activate(session: session(pid: 4242))
        #expect(activated == [4242])
    }

    @Test func missingApplicationNameActivatesWhenProcessExists() throws {
        var activated: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Ghostty", pid: pid) },
            activateApp: { activated.append($0) }
        )
        let s = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "proj",
            projectPath: "/p", status: .working, connectionID: 1,
            activationContext: SessionActivationContext(pid: 4242)
        )
        try service.activate(session: s)
        #expect(activated == [4242])
    }

    @Test func cliPidFallsBackToNamedAppActivation() throws {
        var activated: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { _ in nil }, // CLI process PID is not an NSRunningApplication
            lookupByName: { name in
                name.lowercased() == "ghostty" ? (localizedName: "Ghostty", pid: 36528) : nil
            },
            activateApp: { activated.append($0) }
        )
        let s = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "proj",
            projectPath: "/p", status: .working, connectionID: 1,
            activationContext: SessionActivationContext(application: "Ghostty", pid: 54498)
        )
        try service.activate(session: s)
        #expect(activated == [36528])
    }

    @Test func nilPidWithApplicationNameActivatesNamedApp() throws {
        var activated: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { _ in nil },
            lookupByName: { name in
                name.lowercased() == "ghostty" ? (localizedName: "Ghostty", pid: 36528) : nil
            },
            activateApp: { activated.append($0) }
        )
        let s = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "proj",
            projectPath: "/p", status: .working, connectionID: 1,
            activationContext: SessionActivationContext(application: "Ghostty", pid: nil)
        )
        try service.activate(session: s)
        #expect(activated == [36528])
    }
}
