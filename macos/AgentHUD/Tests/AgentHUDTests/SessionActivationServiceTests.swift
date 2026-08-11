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
        let service = NSRunningApplicationActivationService()
        #expect(throws: SessionActivationError.processNotFound) {
            try service.activate(session: session(pid: Int32.max - 1))
        }
    }
}
