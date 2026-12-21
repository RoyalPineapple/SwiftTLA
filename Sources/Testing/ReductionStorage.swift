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

    static var local: Self {
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return Self(root: overrideRoot ?? directory.appendingPathComponent(".build/swifttla/reductions", isDirectory: true))
    }
    func digest(_ behavior: Data) -> String {
        SHA256.hash(data: behavior).map { String(format: "%02x", $0) }.joined()
    }

    private let root: URL

    init(root: URL) {
        self.root = root
    }

    /// The handle names the complete file relative to the cache root. Disk failures never repeat a build
    /// or mask errors from the checker. A cold build already installed its result before returning the bytes.
    func resolve(
        key: Data, accept: (Data) throws -> Bool, build: () throws -> Data?
    ) throws -> (handle: String?, loaded: Bool, bytes: Int) {
        let handle = digest(key) + ".reduction"
        let directory = openDirectory()
        defer { if directory >= 0 { close(directory) } }
        let lock = directory >= 0 ? acquire(handle + ".lock", in: directory) : -1
        defer { if lock >= 0 { close(lock) } }
        if lock >= 0, let payload = readEntry(handle, in: directory), try accept(payload) {
            return (handle, true, Self.headerSize + payload.count)
        }
        guard let payload = try build(), lock >= 0, publish(payload, as: handle, in: directory) else {
            return (nil, false, 0)
        }
        return (handle, false, Self.headerSize + payload.count)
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
    private func acquire(_ name: String, in directory: Int32) -> Int32 {
        let descriptor = openat(directory, name, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return -1 }
        guard regularFileSize(descriptor) != nil else {
            close(descriptor)
            return -1
        }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            close(descriptor)
            return -1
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
