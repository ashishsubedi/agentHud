import Darwin
import Foundation
import os

/// POSIX AF_UNIX NDJSON server (plan §7-9). Socket lifecycle per §8:
/// stale socket files are probed and reclaimed; live sockets are never
/// deleted. One blocking read task per connection (plan §4: low IPC
/// volume; a detached per-connection task is the boring default —
/// ponytail: blocking read per connection, switch to kqueue if many
/// connections ever appear).
final class SocketServer: @unchecked Sendable {
    typealias ConnectionID = Int

    enum ConnectionEvent: Sendable, Equatable {
        case connected(ConnectionID)
        case disconnected(ConnectionID)
    }

    enum Error: Swift.Error, Equatable {
        case invalidSocketPath(String)
        case liveSocketInUse(String)
        case bindFailed(String)
        case listenFailed(String)
    }

    static let socketFileName = "agent-hud.sock"

    let socketPath: String
    let serverVersion: String
    private let onMessage: @Sendable (ConnectionID, IPCMessage) -> Void
    private let onConnectionChange: @Sendable (ConnectionEvent) -> Void

    private let lock = NSLock()
    private var listenerFD: Int32 = -1
    private var connectionFDs: [ConnectionID: Int32] = [:]
    private var connectionThreads: [ConnectionID: Thread] = [:]
    private var acceptThread: Thread?
    private var nextConnectionID: ConnectionID = 0
    private var ownsSocketFile = false
    private var isStarted = false

    init(socketPath: String,
         serverVersion: String = "0.1.0",
         onMessage: @escaping @Sendable (ConnectionID, IPCMessage) -> Void = { _, _ in },
         onConnectionChange: @escaping @Sendable (ConnectionEvent) -> Void = { _ in }) {
        self.socketPath = socketPath
        self.serverVersion = serverVersion
        self.onMessage = onMessage
        self.onConnectionChange = onConnectionChange
    }

    // MARK: - Lifecycle

    func start() throws {
        lock.lock()
        let alreadyStarted = isStarted
        lock.unlock()
        guard !alreadyStarted else { return }

        // Prevent SIGPIPE from terminating process on broken socket writes
        signal(SIGPIPE, SIG_IGN)

        try Self.prepareSocketDirectory(for: socketPath)

        if FileManager.default.fileExists(atPath: socketPath) {
            guard !Self.isSocketLive(socketPath) else {
                throw Error.liveSocketInUse(socketPath)
            }
            unlink(socketPath)
            Logger.ipc.info("reclaimed stale socket at \(self.socketPath, privacy: .public)")
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw Error.bindFailed(String(cString: strerror(errno)))
        }
        var addr = Self.address(for: socketPath)
        guard Self.bind(fd, &addr) == 0 else {
            let message = String(cString: strerror(errno))
            Darwin.close(fd)
            throw Error.bindFailed(message)
        }
        chmod(socketPath, 0o700)
        guard listen(fd, 8) == 0 else {
            let message = String(cString: strerror(errno))
            Darwin.close(fd)
            unlink(socketPath)
            throw Error.listenFailed(message)
        }

        lock.lock()
        listenerFD = fd
        ownsSocketFile = true
        isStarted = true
        lock.unlock()

        let acceptThread = Thread { [weak self] in
            if let self { self.acceptLoop(fd) }
        }
        acceptThread.name = "AgentHUD-accept"
        acceptThread.start()
        lock.lock()
        self.acceptThread = acceptThread
        lock.unlock()
        Logger.ipc.info("listening on \(self.socketPath, privacy: .public)")
    }

    func stop() {
        lock.lock()
        guard isStarted else { lock.unlock(); return }
        isStarted = false
        let listener = listenerFD
        listenerFD = -1
        let connections = connectionFDs
        let threads = Array(connectionThreads.values)
        connectionFDs.removeAll()
        connectionThreads.removeAll()
        let owned = ownsSocketFile
        ownsSocketFile = false
        lock.unlock()

        if listener >= 0 {
            shutdown(listener, SHUT_RDWR)
            Darwin.close(listener)
        }
        for (_, fd) in connections {
            shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        if owned { unlink(socketPath) }
        _ = threads
    }

    // MARK: - Socket directory (reuses AppSupport 0700 helper)

    static func prepareSocketDirectory(for socketPath: String) throws {
        let fileURL = URL(fileURLWithPath: socketPath)
        let parent = fileURL.deletingLastPathComponent()
        guard fileURL.lastPathComponent == socketFileName,
              parent.lastPathComponent == AppSupport.directoryName,
              socketPath.utf8.count < 104 else {
            throw Error.invalidSocketPath(socketPath)
        }
        _ = try AppSupport.prepareDirectory(in: parent.deletingLastPathComponent())
    }

    // MARK: - Stale socket probe

    /// True if a live listener answers on `path`. Never true-skipped on
    /// ambiguity: nonblocking connect with 1s poll; refusal/missing file
    /// means stale (safe to reclaim), anything else means live (never
    /// delete).
    private static func isSocketLive(_ path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return true }
        defer { Darwin.close(fd) }
        var addr = address(for: path)
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let result = withUnsafePointer(to: &addr) { ptr in
            Darwin.connect(fd, UnsafeRawPointer(ptr).assumingMemoryBound(to: sockaddr.self),
                           socklen_t(MemoryLayout<sockaddr_un>.size))
        }
        if result == 0 { return true }
        if errno == EINPROGRESS {
            for _ in 0..<5 {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let pr = poll(&pfd, 1, 200)
                if pr < 0 {
                    if errno == EINTR { continue }
                    return true
                }
                if pr > 0 {
                    var error: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    if getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &len) == 0 {
                        return error == 0
                    }
                    return true
                }
            }
            return true
        }
        if errno == ECONNREFUSED || errno == ENOENT || errno == ENOTSOCK {
            return false
        }
        return true
    }

    private static func address(for path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            for (i, b) in bytes.enumerated() where i < 103 {
                ptr[i] = Int8(bitPattern: b)
            }
        }
        return addr
    }

    private static func bind(_ fd: Int32, _ addr: inout sockaddr_un) -> Int32 {
        withUnsafePointer(to: &addr) { ptr in
            Darwin.bind(fd, UnsafeRawPointer(ptr).assumingMemoryBound(to: sockaddr.self),
                        socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }

    // MARK: - Accept loop

    private func acceptLoop(_ listener: Int32) {
        while true {
            let clientFD = accept(listener, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            var nosigpipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

            lock.lock()
            let id = nextConnectionID
            nextConnectionID += 1
            connectionFDs[id] = clientFD
            lock.unlock()

            onConnectionChange(.connected(id))

let thread = Thread { [weak self] in
            if let self { self.connectionLoop(id, clientFD) }
        }
            thread.name = "AgentHUD-conn-\(id)"
            lock.lock()
            connectionThreads[id] = thread
            lock.unlock()
            thread.start()
        }
    }

    // MARK: - Per-connection read loop

    private func connectionLoop(_ id: ConnectionID, _ fd: Int32) {
        var framer = LineFramer()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var keepReading = true
        while keepReading {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            let chunk = Data(buffer[0..<n])
            let lines: [String]
            do {
                lines = try framer.append(chunk)
            } catch {
                Logger.ipc.error("conn \(id, privacy: .public): framing error, closing: \(String(describing: error))")
                break
            }
            for line in lines {
                if !handleLine(id: id, fd: fd, line: line) {
                    keepReading = false
                    break
                }
            }
        }
        do {
            try framer.finish()
        } catch {
            Logger.ipc.error("conn \(id, privacy: .public): EOF mid-line, closing: \(String(describing: error))")
        }
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        lock.lock()
        connectionFDs.removeValue(forKey: id)
        connectionThreads.removeValue(forKey: id)
        lock.unlock()
        onConnectionChange(.disconnected(id))
    }

    /// Handles one decoded line. Returns false when the connection must
    /// be closed (framing/JSON/version failures), true to keep reading.
    private func handleLine(id: ConnectionID, fd: Int32, line: String) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            Logger.ipc.error("conn \(id, privacy: .public): unparseable JSON line, closing")
            return false
        }
        if let version = json["version"] as? Int, version != 1 {
            Logger.ipc.error("conn \(id, privacy: .public): unsupported protocol version \(version), closing")
            return false
        }
        guard json["type"] is String, json["id"] is String else {
            Logger.ipc.error("conn \(id, privacy: .public): envelope missing type or id, closing")
            return false
        }

        let message: IPCMessage
        do {
            message = try IPCMessage.decode(Data(line.utf8))
        } catch {
            sendErrorAck(fd: fd, messageId: json["id"] as? String ?? "", error: String(describing: error))
            return true
        }

        onMessage(id, message)

        if message.type == .hello {
            send(fd: fd, message: helloAckMessage())
        } else {
            send(fd: fd, message: ackMessage(messageId: message.id, success: true))
        }
        return true
    }

    // MARK: - Outgoing messages

    func send(connectionID: ConnectionID, message: IPCMessage) {
        lock.lock()
        let fd = connectionFDs[connectionID]
        lock.unlock()
        guard let fd else { return }
        send(fd: fd, message: message)
    }

    private func helloAckMessage() -> IPCMessage {
        IPCMessage(version: 1, id: UUID().uuidString, timestamp: Date(), agent: "agenthud",
                   sessionId: nil, type: .helloAck,
                   payload: .helloAck(HelloAckPayload(serverVersion: serverVersion)))
    }

    private func ackMessage(messageId: String, success: Bool, error: String? = nil) -> IPCMessage {
        IPCMessage(version: 1, id: UUID().uuidString, timestamp: Date(), agent: "agenthud",
                   sessionId: nil, type: .ack,
                   payload: .ack(AckPayload(messageId: messageId, success: success, error: error)))
    }

    private func sendErrorAck(fd: Int32, messageId: String, error: String) {
        send(fd: fd, message: ackMessage(messageId: messageId, success: false, error: error))
    }

    private func send(fd: Int32, message: IPCMessage) {
        guard var data = try? IPCMessage.encode(message) else { return }
        data.append(0x0a)
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < data.count {
                let n = write(fd, buffer.baseAddress!.advanced(by: sent), data.count - sent)
                if n < 0 {
                    if errno == EINTR { continue }
                    break
                }
                sent += n
            }
        }
    }
}