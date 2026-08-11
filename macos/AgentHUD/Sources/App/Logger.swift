import os

extension Logger {
    static let ipc = Logger(subsystem: "com.agenthud.app", category: "IPC")
    static let state = Logger(subsystem: "com.agenthud.app", category: "State")
    static let notification = Logger(subsystem: "com.agenthud.app", category: "Notification")
    static let activation = Logger(subsystem: "com.agenthud.app", category: "Activation")
}