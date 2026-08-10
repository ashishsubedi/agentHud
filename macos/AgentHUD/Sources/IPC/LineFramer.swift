import Foundation

/// Byte-to-line framing for newline-delimited JSON (plan §9).
/// - Lines split on `\n`; empty lines are ignored.
/// - Maximum line length 64 KiB; over-limit poisons the framer (the
///   connection must be closed by the caller).
/// - NUL bytes anywhere in the stream poison the framer.
struct LineFramer {
    enum Error: Swift.Error, Equatable {
        case tooLong
        case nulByte
        case eofMidLine
    }

    static let maxLineBytes = 64 * 1024

    private var buffer = Data()
    private var poison: LineFramer.Error?

    /// Appends a chunk and returns every complete line it closes.
    /// A poisoned framer keeps throwing its original error.
    mutating func append(_ chunk: Data) throws -> [String] {
        if let poison { throw poison }
        if chunk.contains(0) { poison = .nulByte; throw Error.nulByte }
        buffer.append(contentsOf: chunk)

        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0a) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if line.isEmpty { continue }
            if line.count > Self.maxLineBytes { poison = .tooLong; throw Error.tooLong }
            lines.append(String(decoding: line, as: UTF8.self))
        }
        if buffer.count > Self.maxLineBytes { poison = .tooLong; throw Error.tooLong }
        return lines
    }

    /// Signals EOF. Throws if a line was left unterminated.
    mutating func finish() throws {
        if let poison { throw poison }
        if !buffer.isEmpty { throw Error.eofMidLine }
    }
}