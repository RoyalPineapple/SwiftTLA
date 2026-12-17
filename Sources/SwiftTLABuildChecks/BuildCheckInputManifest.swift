import Crypto
import Foundation
#if canImport(Darwin)
import Darwin
#elseif os(Linux)
import Glibc
#endif
#if os(macOS)
import MachO
#endif

/// A build's declared closure of inputs that can affect the check.
/// Include sources, helpers, dependencies, toolchain inputs and linked modules. Pass no manifest when the closure is unknown.
public struct BuildCheckInputManifest: Codable, Equatable, Sendable {
    public let target: String
    public let compilerFlags: [String]
    /// Stable input role to absolute file path. Each file is read and hashed before use.
    public let files: [String: String]
    /// Environment variables on which the check depends, as observed in the host process.
    public let environmentKeys: [String]

    public init(target: String, compilerFlags: [String], files: [String: String], environmentKeys: [String] = []) {
        self.target = target
        self.compilerFlags = compilerFlags
        self.files = files
        self.environmentKeys = environmentKeys
    }
}

struct CapturedBuildCheckInputs: Encodable, Equatable {
    struct File: Encodable, Equatable {
        let role: String
        let path: String
        let digest: String
    }

    struct Environment: Encodable, Equatable {
        let name: String
        let value: String?
    }

    let target: String
    let compilerFlags: [String]
    let declaredFiles: [File]
    let environment: [Environment]
    let host: String
    let operatingSystem: String
    let loadedLibraries: [File]

    static func capture(_ manifest: BuildCheckInputManifest) throws -> Self {
        guard !manifest.target.isEmpty, !manifest.files.isEmpty,
              manifest.files.keys.allSatisfy({ !$0.isEmpty }), manifest.environmentKeys.allSatisfy({ !$0.isEmpty }) else {
            throw BuildCheckInputError.unavailable
        }
        let declaredFiles = try manifest.files.sorted { $0.key < $1.key }.map { role, path in
            guard path.hasPrefix("/") else { throw BuildCheckInputError.unavailable }
            return try File(role: role, path: path, digest: BuildCheckDigest.file(at: path))
        }
        let process = ProcessInfo.processInfo
        let dependencyKeys = ["LANG", "LC_ALL", "LC_CTYPE", "TZ", "DYLD_LIBRARY_PATH", "DYLD_FRAMEWORK_PATH",
                              "DYLD_INSERT_LIBRARIES", "LD_LIBRARY_PATH", "LD_PRELOAD", "LD_AUDIT"]
        let actualEnvironment = process.environment
        let environment = Set(manifest.environmentKeys + dependencyKeys).sorted().map {
            Environment(name: $0, value: actualEnvironment[$0])
        }
        let runtime = try attachedRuntime()
        return Self(target: manifest.target, compilerFlags: manifest.compilerFlags, declaredFiles: declaredFiles,
            environment: environment, host: runtime.host, operatingSystem: process.operatingSystemVersionString,
            loadedLibraries: runtime.libraries)
    }

    private static func attachedRuntime() throws -> (host: String, libraries: [File]) {
        #if os(macOS)
        let count = _dyld_image_count()
        guard count > 0, let executable = _dyld_get_image_name(0) else { throw BuildCheckInputError.unavailable }
        let host = try BuildCheckMachO.diskBackedIdentity(at: 0, path: String(cString: executable))
        let libraries = try (1..<count).map { index in
            guard let image = _dyld_get_image_name(index) else { throw BuildCheckInputError.unavailable }
            let path = String(cString: image)
            guard path.hasPrefix("/") else { throw BuildCheckInputError.unavailable }
            // Apple system images can reside only in the dyld shared cache. The key also binds the OS build.
            if BuildCheckMachO.isOperatingSystemImage(path) {
                return File(role: "system", path: path, digest: "operating-system")
            }
            return try File(role: "loaded", path: path, digest: BuildCheckMachO.diskBackedIdentity(at: index, path: path))
        }
        guard _dyld_image_count() == count else { throw BuildCheckInputError.unavailable }
        return (host, libraries.sorted { $0.path < $1.path })
        #elseif os(Linux)
        let hostPath = "/proc/self/exe"
        let host = try BuildCheckDigest.file(at: hostPath)
        let hostIdentity = try FileManager.default.destinationOfSymbolicLink(atPath: hostPath)
        let mappings = try String(contentsOfFile: "/proc/self/maps", encoding: .utf8)
        var files: [String: UInt64] = [:]
        for line in mappings.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", maxSplits: 5)
            guard fields.count >= 5 else { throw BuildCheckInputError.unavailable }
            if !fields[1].contains("x") { continue }
            guard fields.count == 6 else { throw BuildCheckInputError.unavailable }
            let path = fields[5].trimmingCharacters(in: .whitespaces)
            if path == "[vdso]" || path == "[vsyscall]" || path == hostIdentity { continue }
            guard path.hasPrefix("/"), let fileNumber = UInt64(fields[4]), fileNumber > 0 else {
                throw BuildCheckInputError.unavailable
            }
            if let previous = files.updateValue(fileNumber, forKey: path), previous != fileNumber {
                throw BuildCheckInputError.unavailable
            }
        }
        let libraries = try files.sorted { $0.key < $1.key }.map { path, fileNumber in
            try File(role: "loaded", path: path, digest: BuildCheckDigest.file(at: path, fileNumber: fileNumber))
        }
        return (host, libraries)
        #else
        throw BuildCheckInputError.unavailable
        #endif
    }
}

#if os(macOS)
enum BuildCheckMachO {
    /// A path that climbs out of a system directory names an ordinary file, whose bytes belong in the key.
    static func isOperatingSystemImage(_ path: String) -> Bool {
        (path.hasPrefix("/usr/lib/") || path.hasPrefix("/System/Library/")) && !path.split(separator: "/").contains("..")
    }

    static func diskBackedIdentity(at index: UInt32, path: String) throws -> String {
        guard path.hasPrefix("/"), let header = _dyld_get_image_header(index), let loadedUUID = uuid(in: header) else {
            throw BuildCheckInputError.unavailable
        }
        return identity(loadedUUID: loadedUUID, fileDigest: try BuildCheckDigest.file(at: path))
    }

    static func identity(loadedUUID: UUID, fileDigest: String) -> String {
        BuildCheckDigest.sha256(Data("\(loadedUUID.uuidString):\(fileDigest)".utf8))
    }

    static func uuid(in header: UnsafePointer<mach_header>) -> UUID? {
        let value = header.pointee
        guard value.magic == MH_MAGIC_64 else { return nil }
        let start = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        let commands = UnsafeRawBufferPointer(start: start, count: Int(value.sizeofcmds))
        return uuid(in: commands, count: Int(value.ncmds))
    }

    static func uuid(in commands: UnsafeRawBufferPointer, count: Int) -> UUID? {
        let minimumSize = MemoryLayout<load_command>.size
        guard count > 0, count <= commands.count / minimumSize else { return nil }
        var offset = 0
        var result: UUID?
        for _ in 0..<count {
            guard commands.count - offset >= minimumSize else { return nil }
            let command = commands.loadUnaligned(fromByteOffset: offset, as: load_command.self)
            let size = Int(command.cmdsize)
            guard size >= minimumSize, size.isMultiple(of: 8), size <= commands.count - offset else { return nil }
            if command.cmd == LC_UUID {
                guard result == nil, size == MemoryLayout<uuid_command>.size else { return nil }
                let bytes = commands.loadUnaligned(fromByteOffset: offset, as: uuid_command.self).uuid
                guard withUnsafeBytes(of: bytes, { $0.contains { $0 != 0 } }) else { return nil }
                result = UUID(uuid: bytes)
            }
            offset += size
        }
        return offset == commands.count ? result : nil
    }
}
#endif

private enum BuildCheckInputError: Error { case unavailable }

enum BuildCheckDigest {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func sha256(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    static func file(at path: String, fileNumber: UInt64? = nil) throws -> String {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw BuildCheckInputError.unavailable }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        let before = try stamp(of: file)
        if let fileNumber, fileNumber != before.inode { throw BuildCheckInputError.unavailable }
        var hasher = SHA256()
        var count = 0
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
            count += chunk.count
        }
        guard before == (try stamp(of: file)), count == before.size else { throw BuildCheckInputError.unavailable }
        return hex(hasher.finalize())
    }

    private static func hex(_ bytes: SHA256.Digest) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private struct Stamp: Equatable {
        let inode: UInt64
        let size: Int64
        let seconds: Int64
        let nanoseconds: Int64
    }

    private static func stamp(of file: FileHandle) throws -> Stamp {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw BuildCheckInputError.unavailable
        }
        #if canImport(Darwin)
        let modified = info.st_mtimespec
        #else
        let modified = info.st_mtim
        #endif
        return Stamp(inode: UInt64(info.st_ino), size: Int64(info.st_size), seconds: Int64(modified.tv_sec),
            nanoseconds: Int64(modified.tv_nsec))
    }
}
