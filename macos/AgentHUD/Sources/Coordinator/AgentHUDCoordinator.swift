import Foundation
import os

@MainActor
final class AgentHUDCoordinator {
    let store: SessionStore
    let notificationManager: NotificationManager
    let alertManager: AlertManager
    private var socketServer: SocketServer?
    private let activationService: SessionActivationService
    var onOpenHUD: (() -> Void)?

    init(
        socketPath: String? = nil,
        store: SessionStore = SessionStore(),
        notificationManager: NotificationManager = NotificationManager(),
        alertManager: AlertManager = AlertManager(),
        activationService: SessionActivationService = NSRunningApplicationActivationService()
    ) {
        self.store = store
        self.notificationManager = notificationManager
        self.alertManager = alertManager
        self.activationService = activationService

        let resolvedPath: String
        if let socketPath {
            resolvedPath = socketPath
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            resolvedPath = AppSupport.directoryURL(in: base).appendingPathComponent(SocketServer.socketFileName).path
        }

        self.socketServer = SocketServer(
            socketPath: resolvedPath,
            onMessage: { [store, notificationManager, alertManager] id, message in
                Task { @MainActor in
                    let wasWorking = message.sessionId.map { store.sessions[$0]?.status == .working } ?? false
                    let isNewPermission: Bool
                    if case .permissionRequested(let payload) = message.payload {
                        isNewPermission = store.permissions[payload.permissionId] == nil
                    } else {
                        isNewPermission = false
                    }

                    store.handleMessage(message, connectionID: id)

                    if case .sessionUpdated(let payload) = message.payload, payload.status == "idle", wasWorking {
                        alertManager.playTaskComplete()
                    }

                    if case .permissionRequested(let payload) = message.payload, isNewPermission {
                        if let request = store.permissions[payload.permissionId] {
                            let session = store.sessions[request.sessionId] ?? AgentSession(
                                sessionId: request.sessionId,
                                agent: message.agent,
                                displayName: request.sessionId,
                                projectPath: "",
                                status: .working,
                                currentTool: request.tool,
                                connectionID: id,
                                lastUpdated: Date()
                            )
                            notificationManager.postNotification(for: request, session: session)
                        }
                    }
                }
            },
            onConnectionChange: { [store] event in
                Task { @MainActor in
                    if case .disconnected(let id) = event {
                        store.handleConnectionDisconnected(connectionID: id)
                    }
                }
            }
        )

        self.notificationManager.onResolve = { [weak self] permissionId, decision in
            Task { @MainActor [weak self] in
                self?.resolvePermission(id: permissionId, decision: decision)
            }
        }
        self.notificationManager.onOpen = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onOpenHUD?()
            }
        }
    }

    func start() throws {
        notificationManager.setup()
        try socketServer?.start()
    }

    func stop() {
        socketServer?.stop()
    }

    func resolvePermission(id: String, decision: PermissionDecision) {
        guard let request = store.resolvePermission(id: id, decision: decision) else { return }

        let agentName = store.sessions[request.sessionId]?.agent ?? "agenthud"
        let resolveMessage = IPCMessage(
            version: 1,
            id: UUID().uuidString,
            timestamp: Date(),
            agent: agentName,
            sessionId: request.sessionId,
            type: .permissionResolve,
            payload: .permissionResolve(
                PermissionResolvePayload(permissionId: request.permissionId, decision: decision)
            )
        )

        socketServer?.send(connectionID: request.connectionID, message: resolveMessage)
        notificationManager.removeNotification(permissionId: request.permissionId)
    }

    func activateSession(id: String) {
        guard let session = store.sessions[id] else { return }
        do {
            try activationService.activate(session: session)
        } catch {
            Logger.activation.error("Session activation failed: \(error, privacy: .public)")
        }
    }
}
