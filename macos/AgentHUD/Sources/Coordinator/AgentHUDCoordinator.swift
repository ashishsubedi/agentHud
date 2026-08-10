import Foundation

@MainActor
final class AgentHUDCoordinator {
    let store: SessionStore
    private var socketServer: SocketServer?

    init(socketPath: String? = nil, store: SessionStore = SessionStore()) {
        self.store = store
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
            onMessage: { [store] id, message in
                Task { @MainActor in
                    store.handleMessage(message, connectionID: id)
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
    }

    func start() throws {
        try socketServer?.start()
    }

    func stop() {
        socketServer?.stop()
    }
}
