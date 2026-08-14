import Foundation
import Testing
@testable import AgentHUD

struct PIDReuseGuardTests {
    @Test func deadHostPidThrowsProcessNotFoundAndNeverActivates() {
        var activatedPids: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { _ in nil },
            lookupByName: { _ in nil },
            activateApp: { activatedPids.append($0) }
        )

        let session = AgentSession(
            sessionId: "ses_dead",
            agent: "opencode",
            displayName: "backend",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 999999
            )
        )

        #expect(throws: SessionActivationError.processNotFound) {
            try service.activate(session: session)
        }
        #expect(activatedPids.isEmpty)
    }

    @Test func recycledHostPidBelongingToDifferentAppThrowsPidMismatch() {
        var activatedPids: [pid_t] = []
        let service = NSRunningApplicationActivationService(
            lookup: { pid in
                // PID 4444 exists, but belongs to Safari, not Ghostty
                (localizedName: "Safari", pid: pid)
            },
            activateApp: { activatedPids.append($0) }
        )

        let session = AgentSession(
            sessionId: "ses_recycled",
            agent: "opencode",
            displayName: "backend",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 4444
            )
        )

        #expect(throws: SessionActivationError.pidMismatch) {
            try service.activate(session: session)
        }
        #expect(activatedPids.isEmpty)
    }

    @Test func deadTargetPidInPhase2StillActivatesPhase1HostApp() throws {
        var phase1Activated: pid_t?
        var phase2Attempted = false

        let hostService = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Ghostty", pid: pid) },
            activateApp: { phase1Activated = $0 }
        )

        let ghosttyStrategy = GhosttyNavigationStrategy(
            runScript: { _ in
                phase2Attempted = true
                throw NSError(domain: "AppleScriptError", code: -1728, userInfo: [NSLocalizedDescriptionKey: "Terminal not found"])
            }
        )

        let navService = CompositeTerminalNavigationService(
            strategies: [.ghostty: ghosttyStrategy]
        )

        let twoPhaseService = TwoPhaseSessionActivationService(
            hostService: hostService,
            navigationService: navService,
            ghosttyStrategy: ghosttyStrategy
        )

        let session = AgentSession(
            sessionId: "ses_stale_target",
            agent: "opencode",
            displayName: "backend",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 1234,
                terminalTarget: TerminalTarget(kind: .ghostty, tty: "/dev/ttys999", processPid: 88888)
            )
        )

        // Must succeed Phase 1 despite Phase 2 target failure
        try twoPhaseService.activate(session: session)

        #expect(phase1Activated == 1234)
        #expect(phase2Attempted == true)
    }

    @Test func deadTmuxPaneInPhase2FallsBackGracefullyToPhase1() throws {
        var phase1Activated: pid_t?

        let hostService = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Ghostty", pid: pid) },
            activateApp: { phase1Activated = $0 }
        )

        let tmuxStrategy = TmuxNavigationStrategy(
            runCommand: { _, _ in
                throw NSError(domain: "TmuxError", code: 1, userInfo: [NSLocalizedDescriptionKey: "can't find pane: %999"])
            }
        )

        let navService = CompositeTerminalNavigationService(
            strategies: [.tmux: tmuxStrategy]
        )

        let twoPhaseService = TwoPhaseSessionActivationService(
            hostService: hostService,
            navigationService: navService,
            ghosttyStrategy: GhosttyNavigationStrategy(runScript: { _ in })
        )

        let session = AgentSession(
            sessionId: "ses_dead_pane",
            agent: "opencode",
            displayName: "backend",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 1234,
                terminalTarget: TerminalTarget(kind: .tmux, paneId: "%999")
            )
        )

        try twoPhaseService.activate(session: session)

        #expect(phase1Activated == 1234)
    }
}
