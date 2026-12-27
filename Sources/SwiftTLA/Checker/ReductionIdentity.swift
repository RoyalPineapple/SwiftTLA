#if canImport(Darwin)
import Darwin
#endif
import Crypto
import Foundation

/// A linked child supplies its behavior at installation. Only code the owner
/// executes itself belongs here, including its owned members and their helpers.
enum ReductionIdentity {
    /// The code this process runs: every loaded image outside the operating system, by the identity
    /// its linker gave it, and the operating system build. Helpers in other files or modules, the library
    /// and the standard library are all in it, so any rebuild gives another identity. Nil when an image
    /// has no identity: a stored reduction is then never used.
    static let runningCode: String? = {
        guard let images = loadedImages(), !images.isEmpty else { return nil }
        let values = ["SwiftTLA.running.v1"] + images.sorted()
        let bytes = values.map { "\($0.utf8.count):\($0)" }.joined().utf8
        return SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }()

    #if canImport(Darwin)
    /// The UUID of each image outside the shared cache, and the system build that fixes the cache.
    private static func loadedImages() -> [String]? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var build = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &build, &size, nil, 0) == 0 else { return nil }
        var images = ["system:" + String(decoding: build.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)]
        for index in 0..<_dyld_image_count() {
            guard let header = _dyld_get_image_header(index) else { return nil }
            let raw = UnsafeRawPointer(header)
            guard raw.load(as: UInt32.self) == 0xfeed_facf else { return nil } // MH_MAGIC_64
            let flags = raw.load(fromByteOffset: 24, as: UInt32.self)
            if flags & 0x8000_0000 != 0 { continue } // MH_DYLIB_IN_CACHE
            guard let uuid = uuid(raw) else { return nil }
            images.append("image:" + uuid)
        }
        return images
    }

    /// The `LC_UUID` load command of the 64-bit image at `header`.
    private static func uuid(_ header: UnsafeRawPointer) -> String? {
        let count = header.load(fromByteOffset: 16, as: UInt32.self)
        var command = header + MemoryLayout<mach_header_64>.size
        for _ in 0..<count {
            let kind = command.load(as: UInt32.self), size = command.load(fromByteOffset: 4, as: UInt32.self)
            if kind == 0x1b { // LC_UUID
                return UnsafeRawBufferPointer(start: command + 8, count: 16).map { String(format: "%02x", $0) }.joined()
            }
            guard size >= 8 else { return nil }
            command += Int(size)
        }
        return nil
    }
    #else
    /// The GNU build ID of each mapped executable file. A file replaced since it was mapped has no identity.
    private static func loadedImages() -> [String]? {
        guard let paths = executableFiles(), !paths.isEmpty else { return nil }
        var images: [String] = []
        for path in paths {
            guard !path.hasSuffix(" (deleted)"), let id = buildID(path) else { return nil }
            images.append("image:" + id)
        }
        return images
    }

    /// The files this process has mapped as code. The kernel returns `/proc/self/maps` a page at a time, so it is
    /// read to its end: `String(contentsOfFile:)` stops after the first page, wherever that page happens to end.
    static func executableFiles() -> Set<String>? {
        guard let file = FileHandle(forReadingAtPath: "/proc/self/maps") else { return nil }
        defer { try? file.close() }
        var maps = Data()
        do {
            while let page = try file.read(upToCount: 1 << 16), !page.isEmpty { maps.append(page) }
        } catch {
            return nil
        }
        var paths = Set<String>()
        for line in String(decoding: maps, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard fields.count == 6, fields[1].contains("x") else { continue }
            let path = fields[5].trimmingCharacters(in: .whitespaces)
            if path.hasPrefix("/") { paths.insert(path) }
        }
        return paths
    }

    /// The `NT_GNU_BUILD_ID` note of the 64-bit little-endian ELF file at `path`.
    private static func buildID(_ path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        func read(_ offset: UInt64, _ count: Int) -> [UInt8]? {
            guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: count),
                  data.count == count else { return nil }
            return [UInt8](data)
        }
        func integer(_ bytes: [UInt8], _ offset: Int, _ width: Int) -> UInt64 {
            (0..<width).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * $1) }
        }
        guard let header = read(0, 64), header[0...3] == [0x7f, 0x45, 0x4c, 0x46], header[4] == 2, header[5] == 1 else {
            return nil
        }
        let table = integer(header, 32, 8), entrySize = Int(integer(header, 54, 2)), entries = Int(integer(header, 56, 2))
        guard entrySize >= 56, let headers = read(table, entrySize * entries) else { return nil }
        for index in 0..<entries {
            let base = index * entrySize
            guard integer(headers, base, 4) == 4 else { continue } // PT_NOTE
            let offset = integer(headers, base + 8, 8), size = Int(integer(headers, base + 32, 8))
            guard size <= 1 << 16, let notes = read(offset, size) else { return nil }
            var position = 0
            while position + 12 <= size {
                let nameSize = Int(integer(notes, position, 4)), descriptionSize = Int(integer(notes, position + 4, 4))
                let kind = integer(notes, position + 8, 4)
                let name = position + 12, description = name + (nameSize + 3) / 4 * 4
                let next = description + (descriptionSize + 3) / 4 * 4
                guard next <= size else { return nil }
                if kind == 3, notes[name..<name + nameSize] == [0x47, 0x4e, 0x55, 0] { // NT_GNU_BUILD_ID, "GNU"
                    return notes[description..<description + descriptionSize].map { String(format: "%02x", $0) }.joined()
                }
                position = next
            }
        }
        return nil
    }
    #endif

    static func digest(_ model: Any.Type) -> String? {
        var path = Set<ObjectIdentifier>()
        return digest(model, path: &path)
    }

    private static func digest(_ model: Any.Type, path: inout Set<ObjectIdentifier>) -> String? {
        let key = ObjectIdentifier(model)
        guard let model = model as? any CheckableModel.Type, let source = model._swiftTLAGeneratedSwift,
              path.insert(key).inserted else { return nil }
        defer { path.remove(key) }
        let name = String(reflecting: model)
        // Local or anonymous contexts can contain process-specific addresses.
        guard !name.contains("(unknown context") else { return nil }
        var values = ["SwiftTLA.executable.v1", name, source.digest, String(Int.bitWidth), source.build]
        for child in source.owned {
            guard let dependency = digest(child, path: &path) else { return nil }
            values.append(dependency)
        }
        let bytes = values.map { "\($0.utf8.count):\($0)" }.joined().utf8
        return SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }
}

extension TLAStateProjection {
    /// Use the field's own formal conversion. Never deserialize an executable
    /// representative or invent a default when a field cannot be decoded.
    @_documentation(visibility: internal)
    public func _restoringField<Value>(_ token: Token, matching _: Value) -> Value? {
        _restoringField(token, as: Value.self)
    }

    @_documentation(visibility: internal)
    public func _restoringField<Value>(_ token: Token, as _: Value.Type) -> Value? {
        guard let value = value(for: token), let type = Value.self as? any TLAValueType.Type,
              let restored = type.init(formalValue: value) else { return nil }
        return restored as? Value
    }
}
