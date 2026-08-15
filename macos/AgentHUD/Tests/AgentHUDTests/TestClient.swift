import Darwin
import Foundation

final class TestClient {
    let fd: Int32

    private var isClosed = false

    init(fd: Int32) { self.fd = fd }
    
    deinit {
        close()
    }

    static func connect(to path: String) throws -> TestClient {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno)!) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            for (i, b) in bytes.enumerated() where i < 103 { ptr[i] = Int8(b) }
        }
        let result = withUnsafePointer(to: &addr) { ptr in
            Darwin.connect(fd, UnsafeRawPointer(ptr).assumingMemoryBound(to: sockaddr.self),
                           socklen_t(MemoryLayout<sockaddr_un>.size))
        }
        guard result == 0 else { Darwin.close(fd); throw POSIXError(POSIXErrorCode(rawValue: errno)!) }
        return TestClient(fd: fd)
    }

    func send(line: String) {
        var data = Data(line.utf8)
        data.append(0x0a)
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < data.count {
                let n = write(fd, buf.baseAddress!.advanced(by: sent), data.count - sent)
                if n < 0 {
                    if errno == EINTR { continue }
                    break
                }
                sent += n
            }
        }
    }

    /// Reads one `\n`-terminated line. Returns nil on EOF/error/timeout.
    func readLine(timeout: Double = 5) throws -> String? {
        var buffer = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = poll(&pfd, 1, 200)
            if pr < 0 { if errno == EINTR { continue }; return nil }
            if pr == 0 { continue }
            var byte = [UInt8](repeating: 0, count: 4096)
            let n = read(fd, &byte, byte.count)
            if n <= 0 { break }
            buffer.append(contentsOf: byte[0..<n])
            if let nl = buffer.firstIndex(of: 0x0a) {
                let line = buffer[buffer.startIndex..<nl]
                return String(decoding: line, as: UTF8.self)
            }
        }
        if let nl = buffer.firstIndex(of: 0x0a) {
            let line = buffer[buffer.startIndex..<nl]
            return String(decoding: line, as: UTF8.self)
        }
        return nil
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        Darwin.close(fd)
    }
}
