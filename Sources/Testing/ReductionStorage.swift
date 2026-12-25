#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Crypto
import Foundation
import SwiftTLA

/// Local storage for a validated reduction. Only the checker knows whether a payload still applies.
struct ReductionStorage: LinkedReductionStore {
    @TaskLocal static var overrideRoot: URL?

    /// The store under the build directory that holds the running test binary, or else under the working directory's
    /// `.build`, or nil when there is neither: the check then keeps its classes in memory and creates no build
    /// directory. A build with `--scratch-path` elsewhere keeps its store beside its products, wherever the test runs.
    static var local: Self? {
        local(image: loadedImage, in: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
    }

    /// The store in the nearest `.build` folder above `image`, or else the one `local(in:)` finds.
    static func local(image: URL?, in directory: URL) -> Self? {
        if let overrideRoot { return Self(root: overrideRoot) }
        var folder = image?.deletingLastPathComponent()
        while let current = folder, current.path != "/", !current.path.isEmpty {
            if current.lastPathComponent == ".build" {
                return Self(root: current.appendingPathComponent("swifttla/reductions", isDirectory: true))
            }
            folder = current.deletingLastPathComponent()
        }
        return local(in: directory)
    }

    /// The file of the binary that holds this code: on Apple platforms the loaded test bundle (the process is a
    /// test runner), elsewhere the test executable.
    private static var loadedImage: URL? {
        #if canImport(Darwin)
        var info = Dl_info()
        guard dladdr(#dsohandle, &info) != 0, let name = info.dli_fname else { return nil }
        return URL(fileURLWithPath: String(cString: name))
        #else
        return Bundle.main.executableURL
        #endif
    }

    static func local(in directory: URL) -> Self? {
        if let overrideRoot { return Self(root: overrideRoot) }
        let build = directory.appendingPathComponent(".build", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: build.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return Self(root: build.appendingPathComponent("swifttla/reductions", isDirectory: true))
    }

    func digest(_ behavior: Data) -> String {
        SHA256.hash(data: behavior).map { String(format: "%02x", $0) }.joined()
    }

    private let root: URL
    /// How long a reader waits for a key another checker holds before it goes on without the store, by the clock.
    /// The store only saves work: a check is correct with or without it.
    private let lockWait: Duration

    init(root: URL, lockWait: Duration = .seconds(10)) {
        self.root = root
        self.lockWait = lockWait
    }

    /// The handle names the complete file relative to the cache root. Disk failures never repeat a build
    /// or mask errors from the checker. A cold build already installed its result before returning the bytes.
    func resolve(
        key: Data, accept: (Data) throws -> Bool, build: () throws -> Data?
    ) throws -> (handle: String?, loaded: Bool, bytes: Int) {
        let results = try resolve(keys: [key], accept: { _, payload in try accept(payload) }, build: { _ in
            guard let payload = try build() else { return [:] }
            return [0: payload]
        })
        return results.first ?? (nil, false, 0)
    }

    /// Hold every distinct lock in the same order, including for overlapping batches.
    /// A failed lock or publication only disables storage for that key.
    func resolve(
        keys: [Data], accept: (Int, Data) throws -> Bool, build: ([Int]) throws -> [Int: Data]
    ) throws -> [(handle: String?, loaded: Bool, bytes: Int)] {
        try resolveBatch(keys: keys, accept: { entries in
            var accepted: Set<Int> = []
            for (index, data) in entries where try accept(index, data) { accepted.insert(index) }
            return accepted
        }, build: build)
    }

    /// Keep one ordered set of locks across the discovery and partition passes.
    /// Missing identities take part in the same exploration without a disk entry.
    func resolveBatch(
        keys: [Data?], accept: ([(Int, Data)]) throws -> Set<Int>, build: ([Int]) throws -> [Int: Data]
    ) throws -> [(handle: String?, loaded: Bool, bytes: Int)] {
        try Task.checkCancellation()
        let handles = keys.map { key in key.map { digest($0) + ".reduction" } }
        let directory = openDirectory()
        defer { if directory >= 0 { close(directory) } }
        var locks: [String: Int32] = [:]
        defer { for descriptor in locks.values { close(descriptor) } }
        if directory >= 0 {
            for handle in Set(handles.compactMap { $0 }).sorted() {
                let lock = try acquire(handle + ".lock", in: directory)
                if lock >= 0 { locks[handle] = lock }
            }
        }

        var results: [(handle: String?, loaded: Bool, bytes: Int)] = handles.map { _ in (nil, false, 0) }
        let entries = handles.enumerated().compactMap { index, name -> (Int, Data)? in
            guard let name, locks[name] != nil, let payload = readEntry(name, in: directory) else { return nil }
            return (index, payload)
        }
        try Task.checkCancellation()
        let accepted = try accept(entries)
        for (index, payload) in entries where accepted.contains(index) {
            results[index] = (handles[index], true, Self.headerSize + payload.count)
        }
        let missing = handles.indices.filter { !results[$0].loaded }
        guard !missing.isEmpty else { return results }
        let built = try build(missing)
        try Task.checkCancellation()
        for index in missing {
            guard let handle = handles[index], let payload = built[index], locks[handle] != nil,
                  publish(payload, as: handle, in: directory) else { continue }
            results[index] = (handle, false, Self.headerSize + payload.count)
        }
        return results
    }

    /// Remove the entries named by `handles`. A check whose witness did not replay on the concrete model removes the
    /// entries it used, so the next check builds them again. Each removal holds its key's lock.
    func evict(_ handles: Set<String>) throws {
        let directory = openDirectory()
        guard directory >= 0 else { return }
        defer { close(directory) }
        for handle in handles.sorted() where handle.hasSuffix(".reduction") && !handle.contains("/") {
            let lock = try acquire(handle + ".lock", in: directory)
            guard lock >= 0 else { continue }
            unlinkat(directory, handle, 0)
            close(lock)
        }
    }

    /// Pin each directory while opening its child. A symlink in a build directory must never redirect a write.
    private func openDirectory() -> Int32 {
        guard root.isFileURL, root.path.hasPrefix("/"), !root.path.utf8.contains(0) else { return -1 }
        let components = root.path.split(separator: "/").map(String.init)
        guard !components.isEmpty, !components.contains("..") else { return -1 }
        #if canImport(Darwin)
        // The system temporary directories use these two aliases on Apple platforms.
        let start = components.first == "var" || components.first == "tmp" ? "/private" : "/"
        #else
        let start = "/"
        #endif
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var directory = open(start, flags)
        for component in components {
            guard directory >= 0 else { return -1 }
            var child = openat(directory, component, flags)
            if child < 0 && errno == ENOENT {
                _ = mkdirat(directory, component, 0o700)
                child = openat(directory, component, flags)
            }
            close(directory)
            directory = child
        }
        return directory
    }

    /// Keep a separate, stable lock file. Replacing the entry must not release waiters on a different inode.
    private func acquire(_ name: String, in directory: Int32) throws -> Int32 {
        let flags = O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        // Darwin can return ENOENT to a concurrent creator of the same lock.
        // One caller creates it. Everyone else opens the winner's stable inode.
        var descriptor = openat(directory, name, flags | O_CREAT | O_EXCL, 0o600)
        if descriptor < 0 && (errno == EEXIST || errno == ENOENT) {
            descriptor = openat(directory, name, flags)
        }
        guard descriptor >= 0 else { return -1 }
        guard regularFileSize(descriptor) != nil else {
            close(descriptor)
            return -1
        }
        // O_NONBLOCK governs open, not flock. A lock held by another
        // process must not prevent a cancelled check from leaving the wait.
        // Measure the wait by the clock, not by adding up the sleeps asked for: on a busy machine each
        // sleep can run far past its request, and the wait must stay bounded anyway.
        var delay: useconds_t = 250
        let clock = ContinuousClock()
        let start = clock.now
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if Task.isCancelled {
                close(descriptor)
                throw CancellationError()
            }
            if code == EINTR { continue }
            guard code == EWOULDBLOCK else {
                close(descriptor)
                return -1
            }
            guard clock.now - start < lockWait else {
                close(descriptor)
                return -1
            }
            usleep(delay)
            delay = min(delay * 2, 10_000)
        }
        return descriptor
    }

    private func regularFileSize(_ descriptor: Int32) -> Int? {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1 else { return nil }
        return Int(exactly: info.st_size)
    }

    // Length followed by a digest bound to both the lookup key and the whole payload.
    private static let headerSize = MemoryLayout<UInt64>.size + SHA256.Digest.byteCount

    private func digest(_ payload: Data, for handle: String) -> Data {
        var hash = SHA256()
        hash.update(data: Data("SwiftTLA.reduction.v1/\(handle)".utf8))
        hash.update(data: payload)
        return Data(hash.finalize())
    }

    private func readEntry(_ name: String, in directory: Int32) -> Data? {
        let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        guard let size = regularFileSize(descriptor), size >= Self.headerSize,
              let header = try? file.read(upToCount: Self.headerSize), header.count == Self.headerSize else { return nil }
        let count = header.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        guard count == size - Self.headerSize else { return nil }
        let payload = (try? file.readToEnd()) ?? Data()
        guard count == payload.count, header.suffix(SHA256.Digest.byteCount) == digest(payload, for: name) else { return nil }
        return payload
    }

    private func publish(_ payload: Data, as name: String, in directory: Int32) -> Bool {
        // Only this key's lock holder can publish. Clean up a partial write left by an interrupted checker.
        let temporary = name + ".partial"
        unlinkat(directory, temporary, 0)
        let descriptor = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            let length = withUnsafeBytes(of: UInt64(payload.count).bigEndian) { Data($0) }
            try file.write(contentsOf: length)
            try file.write(contentsOf: digest(payload, for: name))
            try file.write(contentsOf: payload)
            try file.synchronize()
            try file.close()
            if renameat(directory, temporary, directory, name) == 0 { return true }
        } catch {
            try? file.close()
        }
        unlinkat(directory, temporary, 0)
        return false
    }
}
