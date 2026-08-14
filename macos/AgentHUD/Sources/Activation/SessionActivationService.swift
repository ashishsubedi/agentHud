import Foundation
import AppKit

public enum SessionActivationError: Error, Equatable, Sendable {
    case noContext
    case processNotFound
    case pidMismatch
}

public protocol SessionActivationService {
    func activate(session: AgentSession) throws
}

public struct NSRunningApplicationActivationService: SessionActivationService {
    private let lookup: (pid_t) -> (localizedName: String?, pid: pid_t)?
    private let lookupByName: (String) -> (localizedName: String?, pid: pid_t)?
    private let activateApp: (pid_t) -> Void

    public init(
        lookup: ((pid_t) -> (localizedName: String?, pid: pid_t)?)? = nil,
        lookupByName: ((String) -> (localizedName: String?, pid: pid_t)?)? = nil,
        activateApp: ((pid_t) -> Void)? = nil
    ) {
        self.lookup = lookup ?? { pid in
            NSRunningApplication(processIdentifier: pid).map { app in
                (localizedName: app.localizedName, pid: pid)
            }
        }
        self.lookupByName = lookupByName ?? { name in
            NSWorkspace.shared.runningApplications.first(where: { app in
                guard let localized = app.localizedName else { return false }
                return localized.caseInsensitiveCompare(name) == .orderedSame ||
                    (app.bundleIdentifier?.localizedCaseInsensitiveContains(name) ?? false)
            }).map { app in
                (localizedName: app.localizedName, pid: app.processIdentifier)
            }
        }
        self.activateApp = activateApp ?? { pid in
            guard let app = NSRunningApplication(processIdentifier: pid) else { return }
            app.activate(options: [.activateAllWindows])
        }
    }

    public func activate(session: AgentSession) throws {
        guard let context = session.activationContext,
              context.pid != nil || context.application != nil else {
            throw SessionActivationError.noContext
        }

        // 1. Try direct PID lookup if PID is available
        if let pid = context.pid {
            if let app = lookup(pid) {
                if let expected = context.application,
                   let actual = app.localizedName,
                   actual.caseInsensitiveCompare(expected) != .orderedSame {
                    throw SessionActivationError.pidMismatch
                }
                activateApp(pid)
                return
            }
        }

        // 2. Fall back to application name lookup
        if let appName = context.application {
            if let app = lookupByName(appName) {
                activateApp(app.pid)
                return
            }
        }

        throw SessionActivationError.processNotFound
    }
}

