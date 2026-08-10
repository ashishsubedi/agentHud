import Foundation
import Testing
@testable import AgentHUD

struct AppSupportTests {
    private func makeTempBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentHUDTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    @Test func createsDirectoryInBase() throws {
        let base = try makeTempBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = try AppSupport.prepareDirectory(in: base)

        #expect(result == base.appendingPathComponent("AgentHUD", isDirectory: true))
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: result.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
    }

    @Test func permissionsAreExactly0700() throws {
        let base = try makeTempBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = try AppSupport.prepareDirectory(in: base)

        let attributes = try FileManager.default.attributesOfItem(atPath: result.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.uint16Value == 0o700)
    }

    @Test func idempotentWhenAlreadyExists() throws {
        let base = try makeTempBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let first = try AppSupport.prepareDirectory(in: base)
        let second = try AppSupport.prepareDirectory(in: base)

        #expect(first == second)
        let attributes = try FileManager.default.attributesOfItem(atPath: second.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.uint16Value == 0o700)
    }

    @Test func resolvesDirectoryURL() throws {
        let base = try makeTempBase()
        defer { try? FileManager.default.removeItem(at: base) }

        #expect(AppSupport.directoryURL(in: base) == base.appendingPathComponent("AgentHUD", isDirectory: true))
    }
}