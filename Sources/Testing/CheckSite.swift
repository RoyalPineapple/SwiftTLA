import Foundation
import SwiftTLA
#if canImport(os)
import os
#else
import Synchronization
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Swift Testing exit tests run in a fresh executable, without captures. The child sends one random
/// identifier before creating its private directory. Only the test process reads and removes it.
struct CheckSite {
    static let marker = "SWIFTTLA-CHECK-SITE "
    static let size = 4096
    // Four native 64-bit words (generation, byte count, source, search), the UTF-8 bytes,
    // then a seal and the closing generation at fixed aligned offsets.
    fileprivate static let header = 32
    fileprivate static let sealOffset = size - 16
    fileprivate static let end = size - 8

    struct Snapshot: Sendable {
        let phase: String
        let source: Int?
        let storage: URL?
    }
    static let file = "current"
    let directory: URL

    private static func folder(_ parent: pid_t, _ id: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("swifttla-\(parent)-\(id.uuidString)", isDirectory: true)
    }

    static func create() -> Self? {
        let id = UUID()
        let folder = folder(getppid(), id)
        writeToStandardError(marker + id.uuidString + "\n")
        guard mkdir(folder.path, 0o700) == 0 else { return nil }
        return Self(directory: folder)
    }

    init?(from output: String) {
        guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix(Self.marker) }),
              let token = UUID(uuidString: String(line.dropFirst(Self.marker.count))),
              line == Self.marker + token.uuidString else { return nil }
        let url = Self.folder(getpid(), token)
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0 else { return nil }
        directory = url
    }

    init(directory: URL) { self.directory = directory }

    /// The child names only a search number, never a path for the parent to follow.
    func storage(_ number: Int) -> URL {
        number == 1 ? directory : directory.appendingPathComponent("search-\(number)", isDirectory: true)
    }
    func remove() { try? FileManager.default.removeItem(at: directory) }

    /// The writer has already stopped. Never follow a symlink or accept an unfinished site.
    func read() -> Snapshot? {
        let fd = open(directory.appendingPathComponent(Self.file).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_size == Self.size,
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: Self.size), data.count == Self.size else { return nil }
        return data.withUnsafeBytes { bytes in
            let stamp = bytes.loadUnaligned(as: UInt64.self)
            let count = bytes.loadUnaligned(fromByteOffset: 8, as: UInt64.self)
            let source = bytes.loadUnaligned(fromByteOffset: 16, as: Int64.self)
            let search = bytes.loadUnaligned(fromByteOffset: 24, as: Int64.self)
            guard stamp != 0, stamp == bytes.loadUnaligned(fromByteOffset: Self.end, as: UInt64.self),
                  count > 0, count <= UInt64(Self.sealOffset - Self.header),
                  source >= -1, source < Int.max, search >= 0, search <= Int.max,
                  bytes.loadUnaligned(fromByteOffset: Self.sealOffset, as: UInt64.self)
                    == Self.seal(stamp, count, source, search, bytes[Self.header..<(Self.header + Int(count))]),
                  let phase = String(bytes: bytes[Self.header..<(Self.header + Int(count))], encoding: .utf8)
            else { return nil }
            return Snapshot(phase: phase, source: source < 0 ? nil : Int(source),
                            storage: search == 0 ? nil : storage(Int(search)))
        }
    }

    /// The same wrapping checksum as discovery receipts. Include the generation and every
    /// field the parent interprets, even when two searches reuse a source or phase.
    fileprivate static func seal(
        _ stamp: UInt64, _ count: UInt64, _ source: Int64, _ search: Int64, _ phase: some Collection<UInt8>
    ) -> UInt64 {
        var tag = (0xcbf29ce484222325 ^ stamp) &* 0x100000001b3
        tag = (tag ^ count) &* 0x100000001b3
        tag = (tag ^ UInt64(bitPattern: source)) &* 0x100000001b3
        tag = (tag ^ UInt64(bitPattern: search)) &* 0x100000001b3
        for byte in phase { tag = (tag ^ UInt64(byte)) &* 0x100000001b3 }
        return tag
    }
}

#if compiler(<6.3) && (os(macOS) || os(Linux))
import Testing

// Swift Testing 6.2 exit bodies cannot capture values. Only the prefix reconstruction
// needs this handoff. Ordinary checks and linked discovery stay concurrent.
private actor ReplaySlot {
    static let process = ReplaySlot()
    private var occupied = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run(_ receipt: String, _ launch: @Sendable () async -> ExitTest.Result?) async -> ExitTest.Result? {
        if occupied {
            await withCheckedContinuation { waiting.append($0) }
        }
        occupied = true
        defer {
            if waiting.isEmpty { occupied = false } else { waiting.removeFirst().resume() }
        }
        guard !Task.isCancelled, receipt.utf8.count <= CheckSite.receiptLimit else { return nil }
        let path = CheckSite.receiptFile(getpid())
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        defer {
            unlink(path)
            close(fd)
        }
        // The child's nonblocking lock probe distinguishes a live publisher from a
        // stale path left behind after PID reuse. Never open or remove an old slot.
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return nil }
        do {
            try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: Data((receipt + "\n").utf8))
        } catch { return nil }
        return await launch()
    }
}

extension CheckSite {
    fileprivate static let receiptLimit = ((64 * 1024 + 2) / 3) * 4

    fileprivate static func receiptFile(_ parent: pid_t) -> String {
        FileManager.default.temporaryDirectory.appendingPathComponent("swifttla-\(parent)-replay").path
    }

    static func currentReceipt() -> String? {
        let fd = open(receiptFile(getppid()), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o777 == 0o600,
              info.st_size > 1, info.st_size <= receiptLimit + 1,
              flock(fd, LOCK_SH | LOCK_NB) != 0, errno == EWOULDBLOCK,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: Int(info.st_size)),
              data.count == info.st_size, data.last == 10 else { return nil }
        return String(data: data.dropLast(), encoding: .ascii)
    }
}

@_documentation(visibility: internal)
public func _withReplayReceipt(_ receipt: String, _ launch: @Sendable () async -> ExitTest.Result?) async -> ExitTest.Result? {
    await ReplaySlot.process.run(receipt, launch)
}

@_documentation(visibility: internal)
public func _readReplayReceipt() -> String {
    guard let receipt = CheckSite.currentReceipt() else { finishChild(.failed) }
    return receipt
}
#endif

/// One synchronous visitor owns the current source. Locking also protects any nested callbacks.
/// The parent reads only after termination. No graph, signal handler, or per-step output stream.
final class ChildSite<Machine: StateMachine>: CheckSiteRecorder {
    private let parent: CheckSite
    #if canImport(os)
    private let lock: OSAllocatedUnfairLock<Writer>
    #else
    private let lock: Mutex<Writer>
    #endif

    /// The lock owns the only reference to the mapping and its publication state.
    private final class Writer {
        var sequence = 0
        var active = 0
        private let bytes: UnsafeMutableRawPointer
        private var generation: UInt64 = 0
        var current = -1
        enum Phase {
            case site(String)
            case enumeration
            case action
        }
        var phase = Phase.site("")
        var assumptions: [String]?
        var lastAction: Machine.Action?
        var actionName = ""
        /// A search names the same few actions again and again, and naming one reads it through `Mirror`.
        var actionNames: [Machine.Action: String] = [:]

        init(_ bytes: UnsafeMutableRawPointer) { self.bytes = bytes }
        deinit { munmap(bytes, CheckSite.size) }

        /// One writer under the lock, one reader after exit. The opening generation survives
        /// the commit, so the optimizer cannot erase it as a dead length reset. A mismatched
        /// generation or seal loses this operation's evidence. Never fall back to a prior search.
        func publish(_ change: () -> Void) {
            generation &+= 1
            bytes.storeBytes(of: generation, as: UInt64.self)
            change()
            var name = switch phase {
            case .site(let text): text
            case .enumeration: "enumerating actions"
            case .action: actionName
            }
            name.withUTF8 { text in
                guard !text.isEmpty, text.count <= CheckSite.sealOffset - CheckSite.header,
                      let start = text.baseAddress else { return }
                let count = UInt64(text.count)
                let source = Int64(current), search = Int64(active)
                bytes.storeBytes(of: count, toByteOffset: 8, as: UInt64.self)
                bytes.storeBytes(of: source, toByteOffset: 16, as: Int64.self)
                bytes.storeBytes(of: search, toByteOffset: 24, as: Int64.self)
                bytes.advanced(by: CheckSite.header).copyMemory(from: start, byteCount: text.count)
                let tag = CheckSite.seal(generation, count, source, search, text)
                bytes.storeBytes(of: tag, toByteOffset: CheckSite.sealOffset, as: UInt64.self)
                bytes.storeBytes(of: generation, toByteOffset: CheckSite.end, as: UInt64.self)
            }
        }
    }

    init?(site: CheckSite? = CheckSite.create()) {
        guard let site else { return nil }
        parent = site
        let fd = open(site.directory.appendingPathComponent(CheckSite.file).path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard ftruncate(fd, off_t(CheckSite.size)) == 0,
              let page = mmap(nil, CheckSite.size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              page != MAP_FAILED else { return nil }
        #if canImport(os)
        lock = OSAllocatedUnfairLock(uncheckedState: Writer(page))
        #else
        lock = Mutex(Writer(page))
        #endif
        self.site("preparing the check")
    }

    /// A retry or a second symmetry plan reuses source numbers. Never look up
    /// that number in the last search, even if this one cannot open its store.
    func beginSearch(retaining: Bool) -> URL? {
        lock.withLock { state in
            state.publish {
                state.current = -1
                state.active = 0
                state.phase = .site("starting the search")
            }
            guard retaining, state.sequence < Int.max else { return nil }
            state.sequence += 1
            let folder = parent.storage(state.sequence)
            guard state.sequence == 1 || mkdir(folder.path, 0o700) == 0 else { return nil }
            state.active = state.sequence
            return folder
        }
    }

    func startingInitial() {
        lock.withLock { state in
            state.publish {
                state.current = -1
                state.active = 0
                state.phase = .site("building the initial states")
            }
        }
    }

    func startingChoice(_ selected: Int, of count: Int) {
        lock.withLock { state in
            guard case .site(let phase) = state.phase,
                  phase.utf8.count <= CheckSite.sealOffset - CheckSite.header - 64 else { return }
            state.publish { state.phase = .site(phase + " [\(selected)/\(count)]") }
        }
    }

    func site(_ phase: String) {
        lock.withLock { state in
            state.publish {
                state.current = -1
                state.phase = .site(phase)
            }
        }
    }

    func invariant(_ name: String, at location: AuthoredBranchLocation?) {
        lock.withLock { state in
            state.publish {
                var phase = "invariant " + name
                if let location { phase += " at \(location)" }
                state.phase = .site(phase)
            }
        }
    }

    func fairness(_ names: [String]) {
        lock.withLock { state in
            guard state.assumptions != names, let json = try? JSONEncoder().encode(names) else { return }
            state.assumptions = names
            writeToStandardError("SWIFTTLA-FAIRNESS " + String(decoding: json, as: UTF8.self) + "\n")
        }
    }

    func source(_ id: Int) {
        lock.withLock { state in
            state.publish {
                state.current = id
            }
        }
    }

    func action(_ value: (any Sendable)?, at source: Int) {
        lock.withLock { state in
            state.publish {
                state.current = source
                guard let action = value as? Machine.Action else {
                    state.phase = .enumeration
                    return
                }
                if state.lastAction != action {
                    if let name = state.actionNames[action] {
                        state.actionName = name
                    } else {
                        state.actionName = "action " + _reportValue(action)
                        if state.actionNames.count < 1 << 16 { state.actionNames[action] = state.actionName }
                    }
                    state.lastAction = action
                }
                state.phase = .action
            }
        }
    }

    func finishedAction(on machine: Any.Type) {
        // A nested member or a probe during an invariant does not own the outer action's site.
        guard machine == Machine.self else { return }
        lock.withLock { state in
            guard case .action = state.phase else { return }
            state.publish { state.phase = .enumeration }
        }
    }

    func temporal(_ property: any Sendable, at id: Int?) {
        guard let property = property as? Machine.Property else { return }
        lock.withLock { state in
            state.publish {
                state.phase = .site("temporal claim " + ClaimSelection<Machine>.name(property))
                state.current = id ?? -1
            }
        }
    }
}
