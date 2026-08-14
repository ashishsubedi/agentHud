import Foundation
import AppKit
import os

public protocol TerminalNavigationStrategy {
    func navigate(target: TerminalTarget) throws
}

public protocol TerminalNavigationService {
    func navigate(target: TerminalTarget) throws
}

public struct HerdrNavigationStrategy: TerminalNavigationStrategy {
    private let runCommand: (String, [String]) throws -> Void

    public init(
        runCommand: ((String, [String]) throws -> Void)? = nil
    ) {
        self.runCommand = runCommand ?? { exe, args in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: exe)
            proc.arguments = args
            try proc.run()
            proc.waitUntilExit()
        }
    }

    public func navigate(target: TerminalTarget) throws {
        let exe = Self.findExecutable("herdr") ?? "/usr/local/bin/herdr"

        // 1. Focus workspace if available
        if let workspaceId = target.workspaceId {
            try? runCommand(exe, ["workspace", "focus", workspaceId])
        }

        // 2. Focus tab if available
        if let tabId = target.tabId {
            try runCommand(exe, ["tab", "focus", tabId])
            return
        }

        // 3. If only paneId is available, attempt to focus tab with paneId handle
        if let paneId = target.paneId {
            try runCommand(exe, ["tab", "focus", paneId])
        }
    }

    private static func findExecutable(_ name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let standardPaths = [
            "\(home)/.local/bin/\(name)",
            "\(home)/.cargo/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        return standardPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }
}

public struct TmuxNavigationStrategy: TerminalNavigationStrategy {
    private let runCommand: (String, [String]) throws -> Void

    public init(runCommand: ((String, [String]) throws -> Void)? = nil) {
        self.runCommand = runCommand ?? { exe, args in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: exe)
            proc.arguments = args
            try proc.run()
            proc.waitUntilExit()
        }
    }

    public func navigate(target: TerminalTarget) throws {
        guard let paneId = target.paneId else { return }

        let tmuxExe = Self.findTmux() ?? "/usr/local/bin/tmux"

        var baseArgs: [String] = []
        if let socketPath = target.socketPath {
            baseArgs = ["-S", socketPath]
        }

        // 1. Select window containing pane
        try runCommand(tmuxExe, baseArgs + ["select-window", "-t", paneId])
        // 2. Select specific pane
        try runCommand(tmuxExe, baseArgs + ["select-pane", "-t", paneId])
    }

    private static func findTmux() -> String? {
        let paths = [
            "/opt/homebrew/bin/tmux",
            "/usr/local/bin/tmux",
            "/usr/bin/tmux",
            "\(FileManager.default.homeDirectoryForCurrentUser.path)/.local/bin/tmux"
        ]
        return paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }
}

public struct GhosttyNavigationStrategy: TerminalNavigationStrategy {
    private let runScript: (String) throws -> Void

    public init(runScript: ((String) throws -> Void)? = nil) {
        self.runScript = runScript ?? { scriptSource in
            // 1. Try NSAppleScript first
            if let script = NSAppleScript(source: scriptSource) {
                var errorDict: NSDictionary?
                script.executeAndReturnError(&errorDict)
                if errorDict == nil {
                    return
                }
            }

            // 2. Fall back to osascript CLI process
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", scriptSource]
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus != 0 {
                throw NSError(domain: "AppleScriptError", code: Int(proc.terminationStatus))
            }
        }
    }

    public func navigate(target: TerminalTarget) throws {
        var hints: [String] = []
        if let paneId = target.paneId { hints.append(paneId) }
        if let tabId = target.tabId { hints.append(tabId) }

        try navigateWithHints(nameHints: hints, workingDirectory: nil)
    }

    public func navigateHostTab(for session: AgentSession) throws {
        let shortId = session.sessionId.count > 6 ? String(session.sessionId.suffix(6)) : session.sessionId

        var nameHints: [String] = []
        if session.activationContext?.terminalTarget?.kind == .herdr {
            nameHints = ["herdr"]
        } else if session.activationContext?.terminalTarget?.kind == .tmux {
            nameHints = ["tmux"]
        } else if session.agent.lowercased() == "opencode" {
            nameHints = ["OpenCode", "opencode"]
        } else if session.agent.lowercased() == "agy" {
            nameHints = ["AGY", "agy", "Antigravity", "antigravity"]
        } else if !session.displayName.isEmpty {
            nameHints = [session.displayName]
        }

        try navigateWithHints(sessionTag: shortId, nameHints: nameHints, workingDirectory: session.projectPath)
    }

    private func navigateWithHints(sessionTag: String? = nil, nameHints: [String], workingDirectory: String?) throws {
        let tagCheck: String
        if let tag = sessionTag, !tag.isEmpty {
            tagCheck = "if (name of t as string) contains \"\(tag)\" then\nselect tab t\nactivate window w\nreturn\nend if"
        } else {
            tagCheck = ""
        }

        let nameChecks = nameHints.map { "(name of t as string) contains \"\($0)\"" }.joined(separator: " or ")
        let dirCondition: String
        if let dir = workingDirectory, !dir.isEmpty {
            dirCondition = "(working directory of term as string) contains \"\(dir)\""
        } else {
            dirCondition = "false"
        }

        let script = """
        tell application "Ghostty"
            activate
            -- Pass 1: Match by exact session ID tag
            \(tagCheck.isEmpty ? "" : """
            repeat with w in windows
                repeat with t in tabs of w
                    \(tagCheck)
                end repeat
            end repeat
            """)

            -- Pass 2: Match by specific agent name hints across all tabs
            repeat with w in windows
                repeat with t in tabs of w
                    \(nameChecks.isEmpty ? "" : "if " + nameChecks + " then\nselect tab t\nactivate window w\nreturn\nend if")
                end repeat
            end repeat

            -- Pass 3: Fall back to working directory match
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with term in terminals of t
                        if \(dirCondition) then
                            select tab t
                            activate window w
                            return
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        """

        try runScript(script)
    }

    public func ensureTerminalTitleTag(session: AgentSession) {
        guard let ttyPath = session.activationContext?.terminalTarget?.tty,
              ttyPath.hasPrefix("/dev/ttys"),
              FileManager.default.fileExists(atPath: ttyPath) else { return }

        let shortId = session.sessionId.count > 6 ? String(session.sessionId.suffix(6)) : session.sessionId
        let agentTitle = session.agent.lowercased() == "opencode" ? "OpenCode" : session.agent.uppercased()
        let tagSequence = "\u{001B}]0;\(agentTitle) [\(shortId)]\u{0007}"

        if let handle = FileHandle(forWritingAtPath: ttyPath) {
            defer { try? handle.close() }
            if let data = tagSequence.data(using: .utf8) {
                try? handle.write(contentsOf: data)
            }
        }
    }
}

public struct CompositeTerminalNavigationService: TerminalNavigationService {
    private let strategies: [TerminalTargetKind: TerminalNavigationStrategy]

    public init(
        strategies: [TerminalTargetKind: TerminalNavigationStrategy] = [
            .herdr: HerdrNavigationStrategy(),
            .tmux: TmuxNavigationStrategy(),
            .ghostty: GhosttyNavigationStrategy()
        ]
    ) {
        self.strategies = strategies
    }

    public func navigate(target: TerminalTarget) throws {
        guard let strategy = strategies[target.kind] else { return }
        try strategy.navigate(target: target)
    }
}

public struct TwoPhaseSessionActivationService: SessionActivationService {
    private let hostService: SessionActivationService
    private let navigationService: TerminalNavigationService
    private let ghosttyStrategy: GhosttyNavigationStrategy

    public init(
        hostService: SessionActivationService = NSRunningApplicationActivationService(),
        navigationService: TerminalNavigationService = CompositeTerminalNavigationService(),
        ghosttyStrategy: GhosttyNavigationStrategy = GhosttyNavigationStrategy()
    ) {
        self.hostService = hostService
        self.navigationService = navigationService
        self.ghosttyStrategy = ghosttyStrategy
    }

    public func activate(session: AgentSession) throws {
        // Phase 1: Host application activation (NSRunningApplication)
        try hostService.activate(session: session)

        // Phase 1.5: If host application is Ghostty, ensure the correct Ghostty tab is selected
        if session.activationContext?.application?.lowercased().contains("ghostty") == true {
            ghosttyStrategy.ensureTerminalTitleTag(session: session)
            try? ghosttyStrategy.navigateHostTab(for: session)
        }

        // Phase 2: Terminal / Multiplexer exact target navigation (Herdr, tmux, etc.)
        if let target = session.activationContext?.terminalTarget {
            do {
                try navigationService.navigate(target: target)
            } catch {
                Logger.activation.warning("Phase 2 exact navigation failed: \(error, privacy: .public). Phase 1 succeeded.")
            }
        }
    }
}
