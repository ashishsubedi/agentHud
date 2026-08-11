import Foundation
import AppKit

enum SessionActivationError: Error, Equatable, Sendable {
    case noContext
    case processNotFound
}

protocol SessionActivationService {
    func activate(session: AgentSession) throws
}

struct NSRunningApplicationActivationService: SessionActivationService {
    func activate(session: AgentSession) throws {
        guard let pid = session.activationContext?.pid else {
            throw SessionActivationError.noContext
        }
        guard let app = NSRunningApplication(processIdentifier: pid_t(pid)) else {
            throw SessionActivationError.processNotFound
        }
        app.activate(options: [])
    }
}
