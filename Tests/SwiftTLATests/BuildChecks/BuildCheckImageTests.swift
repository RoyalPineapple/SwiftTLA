#if os(macOS)
import Foundation
import MachO
import Testing
@testable import SwiftTLABuildChecks

struct BuildCheckImageTests {
    @Test("The same replacement file hashes differently for two loaded image identities")
    func bindsRunningImageAndDiskBytes() throws {
        let header = try #require(_dyld_get_image_header(0))
        let running = try #require(BuildCheckMachO.uuid(in: header))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("host")
        try Data("original file".utf8).write(to: path)
        let before = try BuildCheckMachO.diskBackedIdentity(at: 0, path: path.path)

        let replacement = Data("replacement file".utf8)
        try replacement.write(to: path, options: .atomic)
        let after = try BuildCheckMachO.diskBackedIdentity(at: 0, path: path.path)
        let replacementDigest = BuildCheckDigest.sha256(replacement)
        var changedUUID = running.uuid
        changedUUID.0 ^= 1
        let anotherImage = UUID(uuid: changedUUID)
        #expect(after != before)
        #expect(after == BuildCheckMachO.identity(loadedUUID: running, fileDigest: replacementDigest))
        #expect(after != BuildCheckMachO.identity(loadedUUID: anotherImage, fileDigest: replacementDigest))
    }

    @Test("Only an image inside a system directory is identified by the operating system build")
    func rejectsSystemPathEscape() {
        #expect(BuildCheckMachO.isOperatingSystemImage("/usr/lib/swift/libswiftCore.dylib"))
        #expect(BuildCheckMachO.isOperatingSystemImage("/System/Library/Frameworks/Foundation.framework/Foundation"))
        #expect(!BuildCheckMachO.isOperatingSystemImage("/usr/lib/../local/lib/libHelper.dylib"))
        #expect(!BuildCheckMachO.isOperatingSystemImage("/usr/local/lib/libHelper.dylib"))
    }

    @Test("A malformed, absent or ambiguous LC_UUID cannot identify a loaded image")
    func rejectsUnavailableUUID() throws {
        let expected = try #require(UUID(uuidString: "10203040-5060-7080-90A0-B0C0D0E0F000"))
        let valid = command(for: expected)
        #expect(uuid(in: valid, count: 1) == expected)
        #expect(uuid(in: Data(), count: 0) == nil)
        #expect(uuid(in: Data(valid.dropLast()), count: 1) == nil)
        #expect(uuid(in: valid + valid, count: 2) == nil)

        let zeros = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
        #expect(uuid(in: command(for: zeros), count: 1) == nil)
    }

    private func uuid(in data: Data, count: Int) -> UUID? {
        data.withUnsafeBytes { BuildCheckMachO.uuid(in: $0, count: count) }
    }

    private func command(for uuid: UUID) -> Data {
        var value = uuid_command()
        value.cmd = UInt32(LC_UUID)
        value.cmdsize = UInt32(MemoryLayout<uuid_command>.size)
        value.uuid = uuid.uuid
        return withUnsafeBytes(of: value) { Data($0) }
    }
}
#endif
