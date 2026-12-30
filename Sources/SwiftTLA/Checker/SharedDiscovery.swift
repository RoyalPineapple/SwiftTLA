import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The check child owns one mutable mapping per column. The parent can open the committed
/// prefix after the child stops. Each row binds one zero-based id to its incoming occurrence.
package struct SharedDiscovery: ~Copyable {
    package typealias Entry = (source: Int?, slot: Int, occurrence: Int)

    private static let magic: UInt64 = 0x5357_544c_4144_0003
    private static let header = 24
    private static let rowBytes = 48
    private static let maximum = 2_097_152
    private static let allowance = 8 * 1024 * 1024
    private static let name = "discovery"
    private static let inputs = "discovery-inputs"
    private let capacity: Int
    private var rows: Region
    private var receipts: Region?
    private var published: Int
    private var used = 0

    // Only the suffix that could not be mapped uses ordinary predecessor storage.
    private var suffix: [Entry] = []

    package var count: Int { published + suffix.count }
    package var acceptsReceipts: Bool {
        guard rows.writing, published < capacity, suffix.isEmpty, used < Self.allowance else { return false }
        switch receipts {
        case .some(let region): return region.hasSpace
        case .none: return false
        }
    }

    private static func length(_ capacity: Int) -> Int? {
        guard MemoryLayout<Int>.size == 8, (1...maximum).contains(capacity) else { return nil }
        return header + capacity * rowBytes
    }

    /// The file grows geometrically from a page. Map only space the file system has already
    /// reserved. An empty sparse mapping could deliver SIGBUS on a full disk.
    private struct Region: ~Copyable {
        let writing: Bool
        private let fd: CInt
        private let limit: Int
        // Stop attempting file growth after the first allocation failure.
        private var stopped = false
        var hasSpace: Bool { writing && !stopped }
        private(set) var size = 0
        private(set) var bytes: UnsafeMutableRawPointer!

        private init(fd: CInt, writing: Bool, limit: Int) {
            self.fd = fd
            self.writing = writing
            self.limit = limit
        }

        static func open(_ folder: CInt, name: String, writing: Bool, limit: Int, minimum: Int) -> Region? {
            let flags = (writing ? O_RDWR | O_CREAT | O_EXCL : O_RDONLY) | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
            let file = openat(folder, name, flags, 0o600)
            guard file >= 0 else { return nil }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & S_IFMT == S_IFREG,
                  info.st_mode & 0o777 == 0o600 || !writing && info.st_mode & 0o777 == 0o400,
                  info.st_size <= limit, let length = Int(exactly: info.st_size) else {
                close(file)
                return nil
            }
            var region = Region(fd: file, writing: writing, limit: limit)
            if writing {
                guard region.reserve(minimum) else {
                    unlinkat(folder, name, 0)
                    return nil
                }
            } else {
                guard length >= minimum else { return nil }
                if length > 0, !region.map(length) { return nil }
            }
            return region
        }

        deinit {
            if let bytes { munmap(bytes, size) }
            close(fd)
        }

        /// Move the page into an immutable value. The descriptor closes on return, including
        /// on failure. The parent still has permission to reopen the on-disk receipts.
        consuming func finish() throws -> Data {
            guard writing else { throw DiscoveryError.readOnly }
            guard fchmod(fd, 0o400) == 0 else { throw DiscoveryError.fileProtection(errno: errno) }
            guard let page = bytes else { return Data() }
            guard mprotect(page, size, PROT_READ) == 0 else { throw DiscoveryError.memoryProtection(errno: errno) }
            bytes = nil
            return Data(bytesNoCopy: page, count: size, deallocator: .unmap)
        }

        private mutating func map(_ length: Int) -> Bool {
            let access = writing ? PROT_READ | PROT_WRITE : PROT_READ
            guard let page = mmap(nil, length, access, MAP_SHARED, fd, 0), page != MAP_FAILED else { return false }
            if let bytes { munmap(bytes, size) }
            bytes = page
            size = length
            return true
        }

        mutating func reserve(_ needed: Int) -> Bool {
            if needed <= size { return true }
            guard hasSpace, needed <= limit else { return false }
            guard grow(to: needed) else { stopped = true; return false }
            return true
        }

        private mutating func grow(to needed: Int) -> Bool {
            let length = min(limit, max(4096, 2 * size, needed))
            #if canImport(Darwin)
            var allocation = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: Int32(F_PEOFPOSMODE),
                                      fst_offset: 0, fst_length: off_t(length - size), fst_bytesalloc: 0)
            guard fcntl(fd, F_PREALLOCATE, &allocation) == 0 else { return false }
            #else
            guard posix_fallocate(fd, off_t(size), off_t(length - size)) == 0 else { return false }
            #endif
            return ftruncate(fd, off_t(length)) == 0 && map(length)
        }
    }

    private static func commit(_ value: Int) -> UInt64 {
        let word = UInt64(value)
        return (~word << 32) | word
    }

    private func row(_ id: Int) -> UnsafeMutableRawPointer {
        rows.bytes.advanced(by: Self.header + id * Self.rowBytes)
    }

    private static func valid(_ id: Int, _ parent: Int, _ slot: Int, _ occurrence: Int) -> Bool {
        occurrence > 0 && (parent == -1 ? slot == 0 : parent >= 0 && parent < id && slot > 0)
    }

    /// The ordinal binds a committed row to its original position. Reject torn fields or payloads.
    private static func seal(_ id: Int, _ record: UnsafeRawPointer, _ start: Int, _ length: Int,
                             in payload: UnsafeRawBufferPointer) -> UInt64 {
        var tag = Self.magic ^ UInt64(id)
        for offset in stride(from: 0, to: 32, by: 8) {
            tag = (tag ^ record.load(fromByteOffset: offset, as: UInt64.self)) &* 0x100000001b3
        }
        for byte in payload[start..<(start + length)] {
            tag = (tag ^ UInt64(byte)) &* 0x100000001b3
        }
        return tag
    }

    /// A zero descriptor means no receipt. Otherwise the low word stores length plus one,
    /// distinguishing empty data from lost evidence. The publication count moves last.
    package mutating func append(id: Int, source: Int?, slot: Int, occurrence: Int, receipt: Data?) throws {
        let parent = source ?? -1
        guard rows.writing else { throw DiscoveryError.readOnly }
        guard id == published + suffix.count, source != -1,
              Self.valid(id, parent, slot, occurrence) else { throw DiscoveryError.rejectedEntry }
        guard suffix.isEmpty, id < capacity, rows.reserve(Self.header + (id + 1) * Self.rowBytes) else {
            suffix.append((source, slot, occurrence))
            return
        }
        let record = row(id)
        let start = used
        var descriptor: UInt64 = 0
        if let receipt, receipt.count <= Self.allowance - used, receipts?.reserve(used + receipt.count) == true {
            descriptor = UInt64(used) << 32 | UInt64(receipt.count + 1)
            if !receipt.isEmpty, let page = receipts?.bytes {
                receipt.copyBytes(to: page.advanced(by: used).assumingMemoryBound(to: UInt8.self), count: receipt.count)
            }
            used += receipt.count
        }
        record.storeBytes(of: parent, as: Int.self)
        record.storeBytes(of: slot, toByteOffset: 8, as: Int.self)
        record.storeBytes(of: occurrence, toByteOffset: 16, as: Int.self)
        record.storeBytes(of: descriptor, toByteOffset: 24, as: UInt64.self)
        // Authenticate the link separately. A damaged script cannot authorize its move,
        // but the parent can still recover everything leading up to it.
        record.storeBytes(of: Self.seal(id, record, 0, 0, in: payload), toByteOffset: 32, as: UInt64.self)
        record.storeBytes(of: Self.seal(id, record, start, used - start, in: payload), toByteOffset: 40, as: UInt64.self)
        published += 1
        rows.bytes.storeBytes(of: Self.commit(published), toByteOffset: 16, as: UInt64.self)
    }

    private var payload: UnsafeRawBufferPointer {
        switch receipts {
        case .some(let region): return UnsafeRawBufferPointer(start: region.bytes, count: region.size)
        case .none: return UnsafeRawBufferPointer(start: nil, count: 0)
        }
    }

    func ancestry(_ id: Int) -> Entry? {
        guard id >= 0, id < published else { return nil }
        return Self.link(id, row(id), payload)
    }

    private static func link(_ id: Int, _ record: UnsafeRawPointer, _ payload: UnsafeRawBufferPointer) -> Entry? {
        let parent = record.load(as: Int.self)
        let slot = record.load(fromByteOffset: 8, as: Int.self)
        let occurrence = record.load(fromByteOffset: 16, as: Int.self)
        guard Self.valid(id, parent, slot, occurrence),
              record.load(fromByteOffset: 32, as: UInt64.self) == seal(id, record, 0, 0, in: payload) else { return nil }
        return (parent < 0 ? nil : parent, slot, occurrence)
    }

    /// Validate the bounds before touching a single byte of a returned receipt.
    private static func read(_ id: Int, _ record: UnsafeRawPointer, _ payload: UnsafeRawBufferPointer)
        -> (entry: Entry, data: Range<Int>?)? {
        guard let entry = link(id, record, payload) else { return nil }
        let descriptor = record.load(fromByteOffset: 24, as: UInt64.self)
        let start = Int(descriptor >> 32)
        let length = descriptor == 0 ? 0 : Int(UInt32(truncatingIfNeeded: descriptor)) - 1
        guard length >= 0, start <= payload.count - length,
              record.load(fromByteOffset: 40, as: UInt64.self) == seal(id, record, start, length, in: payload) else { return nil }
        return (entry, descriptor == 0 ? nil : start..<(start + length))
    }

    package func entry(_ id: Int) -> Entry? {
        guard id >= 0, id < count else { return nil }
        if id >= published { return suffix[id - published] }
        return Self.read(id, row(id), payload)?.entry
    }

    package func receipt(_ id: Int) -> Data? {
        guard id >= 0, id < published, let span = Self.read(id, row(id), payload)?.data else { return nil }
        if span.isEmpty { return Data() }
        return Data(payload[span])
    }

    /// On any failure consuming this owner retires both mappings and their descriptors.
    /// No writable page, file handle or writer is retained by the published graph.
    package consuming func finish() throws -> Frozen {
        let records = try rows.finish()
        let inputs: Data
        if let receipts = consume receipts {
            inputs = try receipts.finish()
        } else {
            inputs = Data()
        }
        return Frozen(rows: records, receipts: inputs, published: published, suffix: suffix)
    }

    /// Copies of the graph share only immutable byte storage and value-semantic suffix rows.
    package struct Frozen: Sendable {
        private let rows: Data
        private let receipts: Data
        private let published: Int
        private let suffix: [Entry]

        fileprivate init(rows: consuming Data, receipts: consuming Data, published: Int, suffix: consuming [Entry]) {
            self.rows = rows
            self.receipts = receipts
            self.published = published
            self.suffix = suffix
        }

        package var count: Int { published + suffix.count }

        package func entry(_ id: Int) -> Entry? {
            guard id >= 0, id < count else { return nil }
            if id >= published { return suffix[id - published] }
            return rows.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                receipts.withUnsafeBytes { (payload: UnsafeRawBufferPointer) in
                    guard let page = bytes.baseAddress else { return nil }
                    let row = page.advanced(by: SharedDiscovery.header + id * SharedDiscovery.rowBytes)
                    return SharedDiscovery.read(id, row, payload)?.entry
                }
            }
        }
    }
}

// Delegate only after validation so failure paths never destroy partially initialized
// noncopyable storage. Swift 6.2 miscompiles that cleanup in the assigning initializer.
extension SharedDiscovery {
    package init?(writing directory: URL, capacity: Int) {
        self.init(directory, requested: capacity)
    }

    package init?(reading directory: URL) {
        self.init(directory, requested: nil)
    }

    private init?(_ directory: URL, requested: Int?) {
        guard let limit = Self.length(requested ?? Self.maximum) else { return nil }
        let folder = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        defer { close(folder) }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { return nil }
        let writing = requested != nil
        guard let records = Region.open(folder, name: Self.name, writing: writing, limit: limit, minimum: Self.header) else { return nil }
        if let requested {
            records.bytes.storeBytes(of: Self.magic, as: UInt64.self)
            records.bytes.storeBytes(of: requested, toByteOffset: 8, as: Int.self)
            records.bytes.storeBytes(of: Self.commit(0), toByteOffset: 16, as: UInt64.self)
        }
        let n = records.bytes.load(fromByteOffset: 8, as: Int.self)
        let count = records.bytes.load(fromByteOffset: 16, as: UInt64.self)
        let admitted = Int(UInt32(truncatingIfNeeded: count))
        guard records.bytes.load(as: UInt64.self) == Self.magic, let bound = Self.length(n), records.size <= bound,
              count == Self.commit(admitted), admitted <= n, Self.header + admitted * Self.rowBytes <= records.size else { return nil }
        self.init(capacity: n, rows: consume records,
                  receipts: Region.open(folder, name: Self.inputs, writing: writing, limit: Self.allowance, minimum: 0),
                  published: admitted)
    }
}
