import Foundation
import SwiftUI
import Testing
@testable import AgentHUD

@MainActor
struct SessionListViewTests {
    @Test func sessionListViewCanBeInstantiated() {
        let session = AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "my-project",
            projectPath: "/tmp/project",
            status: .working,
            currentTool: "bash",
            connectionID: 1
        )
        let view = SessionListView(sessions: [session])
        #expect(view.sessions.count == 1)
        #expect(view.sessions.first?.displayName == "my-project")
    }
}
