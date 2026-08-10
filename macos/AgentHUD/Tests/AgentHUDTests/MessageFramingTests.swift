import Foundation
import Testing
@testable import AgentHUD

struct MessageFramingTests {
    private let maxLineBytes = 64 * 1024

    @Test func singleLineMessage() throws {
        var framer = LineFramer()
        let lines = try framer.append(Data("hello\n".utf8))
        #expect(lines == ["hello"])
    }

    @Test func reassemblesMessageSplitAcrossChunks() throws {
        var framer = LineFramer()
        var received: [String] = []
        for byte in "hello world\n".utf8 {
            received += try framer.append(Data([byte]))
        }
        #expect(received == ["hello world"])
    }

    @Test func messagesSplitAcrossTwoChunks() throws {
        var framer = LineFramer()
        let first = try framer.append(Data("ab\ncd".utf8))
        #expect(first == ["ab"])
        let second = try framer.append(Data("\nef\n".utf8))
        #expect(second == ["cd", "ef"])
    }

    @Test func twoMessagesInOnePacket() throws {
        var framer = LineFramer()
        let lines = try framer.append(Data("one\ntwo\n".utf8))
        #expect(lines == ["one", "two"])
    }

    @Test func messageExactlyAt64KiBLimitAccepted() throws {
        var framer = LineFramer()
        let line = String(repeating: "a", count: maxLineBytes) + "\n"
        let lines = try framer.append(Data(line.utf8))
        #expect(lines.count == 1)
        #expect(lines[0].utf8.count == maxLineBytes)
    }

    @Test func messageOver64KiBLimitRejected() throws {
        var framer = LineFramer()
        let line = String(repeating: "a", count: maxLineBytes + 1) + "\n"
        #expect(throws: LineFramer.Error.tooLong) {
            _ = try framer.append(Data(line.utf8))
        }
    }

    @Test func partialLineOver64KiBRejected() throws {
        var framer = LineFramer()
        #expect(throws: LineFramer.Error.tooLong) {
            _ = try framer.append(Data(String(repeating: "a", count: maxLineBytes + 1).utf8))
        }
    }

    @Test func framerStaysPoisonedAfterOverLimit() throws {
        var framer = LineFramer()
        #expect(throws: LineFramer.Error.tooLong) {
            _ = try framer.append(Data(String(repeating: "a", count: maxLineBytes + 1).utf8))
        }
        #expect(throws: LineFramer.Error.tooLong) {
            _ = try framer.append(Data("small\n".utf8))
        }
        #expect(throws: LineFramer.Error.tooLong) {
            try framer.finish()
        }
    }

    @Test func nulByteRejected() throws {
        var framer = LineFramer()
        #expect(throws: LineFramer.Error.nulByte) {
            _ = try framer.append(Data([0x61, 0x00, 0x0a]))
        }
    }

    @Test func nulByteInTailRejected() throws {
        var framer = LineFramer()
        _ = try framer.append(Data("start\npartial".utf8))
        #expect(throws: LineFramer.Error.nulByte) {
            _ = try framer.append(Data([0x00]))
        }
    }

    @Test func eofMidLineReported() throws {
        var framer = LineFramer()
        let lines = try framer.append(Data("complete\npartial".utf8))
        #expect(lines == ["complete"])
        #expect(throws: LineFramer.Error.eofMidLine) {
            try framer.finish()
        }
    }

    @Test func eofAfterCompleteLinesIsClean() throws {
        var framer = LineFramer()
        _ = try framer.append(Data("done\n".utf8))
        try framer.finish()
    }

    @Test func emptyLinesIgnored() throws {
        var framer = LineFramer()
        let lines = try framer.append(Data("\n\none\n\n".utf8))
        #expect(lines == ["one"])
    }
}