import Foundation
import Testing
@testable import AgentHUD

struct TerminalNavigationServiceTests {
    @Test func herdrStrategyExecutesWorkspaceAndTabFocus() throws {
        var ranCommands: [(executable: String, args: [String])] = []

        let strategy = HerdrNavigationStrategy(
            runCommand: { exe, args in
                ranCommands.append((exe, args))
            }
        )

        let target = TerminalTarget(
            kind: .herdr,
            paneId: "wG:p8",
            tabId: "wG:t6",
            workspaceId: "wG"
        )

        try strategy.navigate(target: target)

        #expect(ranCommands.count == 2)
        #expect(ranCommands[0].executable.contains("herdr") == true)
        #expect(ranCommands[0].args == ["workspace", "focus", "wG"])
        #expect(ranCommands[1].args == ["tab", "focus", "wG:t6"])
    }

    @Test func herdrStrategyExecutesTabFocusWithOnlyTabId() throws {
        var ranCommands: [(executable: String, args: [String])] = []

        let strategy = HerdrNavigationStrategy(
            runCommand: { exe, args in
                ranCommands.append((exe, args))
            }
        )

        let target = TerminalTarget(
            kind: .herdr,
            tabId: "wG:t6"
        )

        try strategy.navigate(target: target)

        #expect(ranCommands.count == 1)
        #expect(ranCommands[0].args == ["tab", "focus", "wG:t6"])
    }

    @Test func tmuxStrategyExecutesSelectWindowAndPane() throws {
        var executedCommands: [[String]] = []

        let strategy = TmuxNavigationStrategy(
            runCommand: { _, args in
                executedCommands.append(args)
            }
        )

        let target = TerminalTarget(
            kind: .tmux,
            paneId: "%4",
            socketPath: "/tmp/tmux-501/default"
        )

        try strategy.navigate(target: target)

        #expect(executedCommands.count == 2)
        #expect(executedCommands[0] == ["-S", "/tmp/tmux-501/default", "select-window", "-t", "%4"])
        #expect(executedCommands[1] == ["-S", "/tmp/tmux-501/default", "select-pane", "-t", "%4"])
    }

    @Test func ghosttyStrategyExecutesAppleScript() throws {
        var scriptExecuted: String?

        let strategy = GhosttyNavigationStrategy(
            runScript: { script in
                scriptExecuted = script
            }
        )

        let target = TerminalTarget(
            kind: .ghostty,
            paneId: "tab-1",
            tabId: "tab-1"
        )

        try strategy.navigate(target: target)

        #expect(scriptExecuted != nil)
        #expect(scriptExecuted?.contains("tab-1") == true)
        #expect(scriptExecuted?.contains("tell application \"Ghostty\"") == true)
        #expect(scriptExecuted?.contains("select tab t") == true)
    }

    @Test func ghosttyStrategyNavigatesHostTab() throws {
        var scriptExecuted: String?

        let strategy = GhosttyNavigationStrategy(
            runScript: { script in
                scriptExecuted = script
            }
        )

        let session = AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "agentHud",
            projectPath: "/Users/ashishsubedi/workspace/agentHud",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 1234,
                terminalTarget: TerminalTarget(kind: .herdr, paneId: "wG:p8", tabId: "wG:t6", workspaceId: "wG")
            )
        )

        try strategy.navigateHostTab(for: session)

        #expect(scriptExecuted != nil)
        #expect(scriptExecuted?.contains("herdr") == true)
        #expect(scriptExecuted?.contains("/Users/ashishsubedi/workspace/agentHud") == true)
        #expect(scriptExecuted?.contains("select tab t") == true)
    }

    @Test func ghosttyStrategyPrioritizesSessionTagInPass1() throws {
        var scriptExecuted: String?

        let strategy = GhosttyNavigationStrategy(
            runScript: { script in
                scriptExecuted = script
            }
        )

        let session = AgentSession(
            sessionId: "ses_abc123456",
            agent: "opencode",
            displayName: "agentHud",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 1234,
                terminalTarget: TerminalTarget(kind: .ghostty)
            )
        )

        try strategy.navigateHostTab(for: session)

        #expect(scriptExecuted != nil)
        #expect(scriptExecuted?.contains("123456") == true)
        #expect(scriptExecuted?.contains("Pass 1: Match by exact session ID tag") == true)
    }

    @Test func twoPhaseActivationExecutesPhase1ThenPhase2() throws {
        var phase1Activated: pid_t?
        var phase2Navigated: TerminalTarget?

        let hostService = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Ghostty", pid: pid) },
            activateApp: { phase1Activated = $0 }
        )

        let mockNavigation = MockTerminalNavigationService { target in
            phase2Navigated = target
        }

        let service = TwoPhaseSessionActivationService(
            hostService: hostService,
            navigationService: mockNavigation,
            ghosttyStrategy: GhosttyNavigationStrategy(runScript: { _ in })
        )

        let target = TerminalTarget(kind: .tmux, paneId: "%2")
        let session = AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "backend",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 1234,
                terminalTarget: target
            )
        )

        try service.activate(session: session)

        #expect(phase1Activated == 1234)
        #expect(phase2Navigated?.kind == .tmux)
        #expect(phase2Navigated?.paneId == "%2")
    }

    @Test func twoPhaseActivationSurvivesPhase2FailureGracefully() throws {
        var phase1Activated: pid_t?

        let hostService = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Ghostty", pid: pid) },
            activateApp: { phase1Activated = $0 }
        )

        let failingNavigation = MockTerminalNavigationService { _ in
            throw CocoaError(.fileNoSuchFile)
        }

        let service = TwoPhaseSessionActivationService(
            hostService: hostService,
            navigationService: failingNavigation,
            ghosttyStrategy: GhosttyNavigationStrategy(runScript: { _ in })
        )

        let target = TerminalTarget(kind: .tmux, paneId: "%99")
        let session = AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "backend",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 1234,
                terminalTarget: target
            )
        )

        // Must not throw because Phase 1 succeeded
        try service.activate(session: session)

        #expect(phase1Activated == 1234)
    }
}

final class MockTerminalNavigationService: TerminalNavigationService, @unchecked Sendable {
    private let onNavigate: (TerminalTarget) throws -> Void

    init(onNavigate: @escaping (TerminalTarget) throws -> Void) {
        self.onNavigate = onNavigate
    }

    func navigate(target: TerminalTarget) throws {
        try onNavigate(target)
    }
}
