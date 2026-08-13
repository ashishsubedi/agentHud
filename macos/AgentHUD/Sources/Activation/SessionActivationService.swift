import Foundation
import AppKit

enum SessionActivationError: Error, Equatable, Sendable {
    case noContext
    case processNotFound
    case pidMismatch
}

protocol SessionActivationService {
    func activate(session: AgentSession) throws
}

struct NSRunningApplicationActivationService: SessionActivationService {
    private let lookup: (pid_t) -> (localizedName: String?, pid: pid_t)?
    private let activateApp: (pid_t) -> Void

    init(
        lookup: ((pid_t) -> (localizedName: String?, pid: pid_t)?)? = nil,
        activateApp: ((pid_t) -> Void)? = nil
    ) {
        self.lookup = lookup ?? { pid in
            NSRunningApplication(processIdentifier: pid).map { app in
                (localizedName: app.localizedName, pid: pid)
            }
        }
        self.activateApp = activateApp ?? { pid in
            guard let app = NSRunningApplication(processIdentifier: pid) else { return }
            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: [.activateIgnoringOtherApps])
            }
        }
    }

    func activate(session: AgentSession) throws {
        guard let pid = session.activationContext?.pid else {
            throw SessionActivationError.noContext
        }
        guard let app = lookup(pid) else {
            throw SessionActivationError.processNotFound
        }
        if let expected = session.activationContext?.application,
           let actual = app.localizedName,
           actual.caseInsensitiveCompare(expected) != .orderedSame {
            throw SessionActivationError.pidMismatch
        }
        activateApp(pid)
    }
}
