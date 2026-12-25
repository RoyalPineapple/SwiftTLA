@testable import CheckFixtures
import Dispatch
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
@testable import SwiftTLATesting
import Testing

struct ReductionStorageTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let key = Data("inventory".utf8)
    private let payload = Data([0, 1, 1])

    private func store(_ key: Data, _ payload: Data) throws -> URL {
        let result = try ReductionStorage(root: root).resolve(key: key, accept: { _ in
            Issue.record("A missing or invalid file reached the checker")
            return false
        }, build: { payload })
        let name = try #require(result.handle)
        let entry = root.appendingPathComponent(name)
        let bytes = try Data(contentsOf: entry)
        #expect(!result.loaded)
        #expect(result.bytes == bytes.count)
        return entry
    }

    @Test("A fresh reader loads a complete entry and rebuilds on a rejected binding")
    func warmAndRejected() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try store(key, payload)
        let bytes = try Data(contentsOf: entry)
        let storage = ReductionStorage(root: root)
        let hit = try storage.resolve(key: key, accept: { $0 == payload }, build: {
            Issue.record("A valid entry was rebuilt")
            return nil
        })
        #expect(hit.loaded)
        #expect(hit.handle == entry.lastPathComponent)
        #expect(hit.bytes == bytes.count)

        // A reader already holding the previous entry must still see that whole entry after publication.
        let reader = try FileHandle(forReadingFrom: entry)
        defer { try? reader.close() }
        let replacement = Data([0, 1, 2])
        var rejected: Data?
        let miss = try storage.resolve(key: key, accept: {
            rejected = $0
            return false
        }, build: { replacement })
        #expect(rejected == payload)
        #expect(!miss.loaded)
        #expect(miss.handle == hit.handle)
        let original = try reader.readToEnd()
        #expect(original == bytes)
        let next = try storage.resolve(key: key, accept: { $0 == replacement }, build: { nil })
        #expect(next.loaded)
    }

    @Test("A key locked by a reader that never finishes is built without the store after a bounded wait",
          .timeLimit(.minutes(1)))
    func abandonedLock() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        // A short wait keeps the test quick; the wait's length is not what it checks.
        let storage = ReductionStorage(root: root, lockWait: .milliseconds(200))
        _ = try store(Data("warm".utf8), payload)
        let lock = root.appendingPathComponent(storage.digest(key) + ".reduction.lock")
        let descriptor = open(lock.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        try #require(descriptor >= 0)
        defer { close(descriptor) }
        try #require(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
        var built = false
        let result = try storage.resolve(key: key, accept: { _ in true }, build: {
            built = true
            return payload
        })
        #expect(built)
        #expect(result.handle == nil && !result.loaded)
    }

    @Test("The local store lives only under an existing .build, and none is created")
    func localNeedsABuildDirectory() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let build = root.appendingPathComponent(".build")
        #expect(ReductionStorage.local(in: root) == nil)
        #expect(!FileManager.default.fileExists(atPath: build.path))
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: false)
        let storage = try #require(ReductionStorage.local(in: root))
        let result = try storage.resolve(key: key, accept: { _ in true }, build: { payload })
        let handle = try #require(result.handle)
        #expect(FileManager.default.fileExists(atPath: build.appendingPathComponent("swifttla/reductions/" + handle).path))
    }

    @Test("The local store is the .build folder above the test binary, wherever the test runs")
    func localFollowsTheBinary() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let elsewhere = root.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let binary = root.appendingPathComponent("cache/.build/arm64-apple-macosx/debug/Tests.xctest/Contents/MacOS/Tests")
        let storage = try #require(ReductionStorage.local(image: binary, in: elsewhere))
        let result = try storage.resolve(key: key, accept: { _ in true }, build: { payload })
        let handle = try #require(result.handle)
        let expected = root.appendingPathComponent("cache/.build/swifttla/reductions/" + handle)
        #expect(FileManager.default.fileExists(atPath: expected.path))
        // A binary outside any .build folder falls back to the working directory, which has none here.
        #expect(ReductionStorage.local(image: root.appendingPathComponent("Derived/Tests"), in: elsewhere) == nil)
    }

    @Test("An evicted entry is gone and the next reader builds it again")
    func evicted() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try store(key, payload)
        try ReductionStorage(root: root).evict([entry.lastPathComponent])
        #expect(!FileManager.default.fileExists(atPath: entry.path))
        let rebuilt = try store(key, payload)
        #expect(rebuilt == entry)
    }

    @Test("Missing, interrupted, truncated, corrupt and swapped entries are misses before validation")
    func damagedFiles() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try store(key, payload)
        let bytes = try Data(contentsOf: entry)
        let other = try store(Data("warehouse".utf8), Data([2, 1, 0]))
        let swapped = try Data(contentsOf: other)
        var corrupted = bytes
        corrupted[corrupted.count - 1] ^= 1
        for bad in [Data(), Data(bytes.dropLast()), corrupted, bytes + Data([1]), swapped] {
            try bad.write(to: entry)
            let rebuilt = try store(key, payload)
            let restored = try Data(contentsOf: rebuilt)
            #expect(restored == bytes)
        }

        try FileManager.default.removeItem(at: entry)
        let temporary = entry.appendingPathExtension("partial")
        try bytes.prefix(4).write(to: temporary)
        _ = try store(key, payload)
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
        try FileManager.default.removeItem(at: root)
        _ = try store(key, payload)
    }

    @Test("Concurrent readers build once and all receive the same complete payload", arguments: 0..<12)
    func concurrentMisses(_ round: Int) async throws {
        let directory = root.appendingPathExtension(String(round))
        defer { try? FileManager.default.removeItem(at: directory) }
        let identity = key
        let results = try await withThrowingTaskGroup(of: (Bool, Data).self) { group in
            for index in 0..<8 {
                group.addTask {
                    var value = Data()
                    let result = try ReductionStorage(root: directory).resolve(key: identity, accept: {
                        value = $0
                        return true
                    }, build: {
                        value = Data(repeating: UInt8(index), count: 65_536)
                        return value
                    })
                    #expect(result.handle != nil)
                    return (result.loaded, value)
                }
            }
            var completed: [(Bool, Data)] = []
            for try await result in group { completed.append(result) }
            return completed
        }
        let builds = results.filter { !$0.0 }
        #expect(results.count == 8)
        #expect(builds.count == 1)
        let values = Set(results.map { $0.1 })
        #expect(values.count == 1)
        #expect(values.first?.count == 65_536)
    }

    @Test("Overlapping batches acquire locks in the same order and build each key once")
    func reversedBatches() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root
        let first = Data("inventory".utf8)
        let second = Data("warehouse".utf8)
        let builds = try await withThrowingTaskGroup(of: [Data].self) { group in
            for keys in [[first, second], [second, first]] {
                group.addTask {
                    var discovered: [Data] = []
                    let results = try ReductionStorage(root: directory).resolve(keys: keys, accept: { index, payload in
                        #expect(payload == keys[index])
                        return payload == keys[index]
                    }, build: { missing in
                        discovered.append(contentsOf: missing.map { keys[$0] })
                        return Dictionary(uniqueKeysWithValues: missing.map { ($0, keys[$0]) })
                    })
                    #expect(results.count == keys.count)
                    #expect(results.allSatisfy { $0.handle != nil })
                    #expect(results.filter { !$0.loaded }.count == discovered.count)
                    return discovered
                }
            }
            var completed: [[Data]] = []
            for try await result in group { completed.append(result) }
            return completed
        }
        #expect(builds.filter { !$0.isEmpty }.count == 1)
        #expect(builds.flatMap { $0 }.count == 2)
        #expect(Set(builds.flatMap { $0 }) == [first, second])
    }

    private final class LockWait: Sendable {
        struct State: Sendable {
            var blocked = false
            var cancelledBeforeRelease = false
            var waiterCancelled = false
            var waiterAccessed = false
        }

        #if canImport(os)
        private let storage = OSAllocatedUnfairLock(initialState: State())
        #else
        private let storage = Mutex(State())
        #endif
        let started = DispatchSemaphore(value: 0)
        let holderEntered = DispatchSemaphore(value: 0)
        let waiterEntered = DispatchSemaphore(value: 0)
        let waiterFinished = DispatchSemaphore(value: 0)

        var state: State { storage.withLock { $0 } }

        func enterReader() throws {
            started.signal()
            guard holderEntered.wait(timeout: .now() + 10) == .success else { throw Failure.discovery }
            waiterEntered.signal()
        }

        func update(_ body: @Sendable (inout State) -> Void) {
            storage.withLock { body(&$0) }
        }
    }

    @Test("Cancelling a reader releases its wait for a held cache key before the holder finishes")
    func cancelledLockWait() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ReductionStorage(root: root)
        let identity = key
        let bytes = payload
        let gate = LockWait()
        let waiter = Task.detached {
            try gate.enterReader()
            defer { gate.waiterFinished.signal() }
            do {
                _ = try storage.resolve(key: identity, accept: { _ in
                    gate.update { $0.waiterAccessed = true }
                    return true
                }, build: {
                    gate.update { $0.waiterAccessed = true }
                    return bytes
                })
                return false
            } catch is CancellationError {
                gate.update { $0.waiterCancelled = true }
                return true
            }
        }
        // The lock holder also drives cancellation. It must remain runnable
        // while synchronous checks occupy the cooperative executor.
        typealias Entry = (handle: String?, loaded: Bool, bytes: Int)
        let holder: Result<Entry, any Error> = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                gate.started.wait()
                continuation.resume(returning: Result {
                    try storage.resolve(key: identity, accept: { _ in false }, build: {
                        gate.holderEntered.signal()
                        guard gate.waiterEntered.wait(timeout: .now() + 3) == .success else { throw Failure.discovery }
                        // Give the reader a turn to contend for this exact key.
                        let blocked = gate.waiterFinished.wait(timeout: .now() + .milliseconds(50)) == .timedOut
                        waiter.cancel()
                        let finished = blocked && gate.waiterFinished.wait(timeout: .now() + 3) == .success
                        gate.update {
                            $0.blocked = blocked && !$0.waiterAccessed
                            $0.cancelledBeforeRelease = finished && $0.waiterCancelled && !$0.waiterAccessed
                        }
                        return bytes
                    })
                })
            }
        }
        let waiterResult = await waiter.result
        #expect(gate.state.blocked)
        #expect(gate.state.cancelledBeforeRelease)
        #expect(!gate.state.waiterAccessed)
        let cancelled = try waiterResult.get()
        let published = try holder.get()
        #expect(cancelled)
        #expect(published.handle != nil && !published.loaded)
        let hit = try storage.resolve(key: identity, accept: { $0 == bytes }, build: {
            Issue.record("The cancelled waiter disturbed the holder's complete entry")
            return nil
        })
        #expect(hit.loaded && hit.handle == published.handle)
    }

    @Test("A batch validates every hit first and publishes the missing keys independently")
    func mixedBatch() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ReductionStorage(root: root)
        _ = try store(key, payload)
        let blockedKey = Data("blocked".utf8)
        let freshKey = Data("fresh".utf8)
        let blocked = root.appendingPathComponent(storage.digest(blockedKey) + ".reduction")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        var accepted: [Int] = []
        var builds = 0
        let results = try storage.resolve(keys: [blockedKey, key, freshKey], accept: { index, data in
            accepted.append(index)
            return data == payload
        }, build: { missing in
            builds += 1
            #expect(accepted == [1])
            #expect(missing == [0, 2])
            return [0: payload, 2: payload]
        })
        #expect(builds == 1)
        #expect(results[0].handle == nil)
        #expect(results[1].loaded)
        #expect(results[2].handle != nil && !results[2].loaded)
    }

    @Test("An unusable cache directory, a blocked publish and an absent reduction never repeat a build")
    func storageIsOptional() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ReductionStorage(root: root)
        try payload.write(to: root)
        var calls = 0
        let blocked = try storage.resolve(key: key, accept: { _ in true }, build: {
            calls += 1
            return payload
        })
        #expect(calls == 1)
        #expect(blocked.handle == nil && !blocked.loaded && blocked.bytes == 0)
        try FileManager.default.removeItem(at: root)

        let absent = try storage.resolve(key: key, accept: { _ in true }, build: {
            calls += 1
            return nil
        })
        #expect(calls == 2)
        #expect(absent.handle == nil && !absent.loaded && absent.bytes == 0)
        let entry = try store(key, payload)
        try FileManager.default.removeItem(at: entry)
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: false)
        let failed = try storage.resolve(key: key, accept: { _ in true }, build: {
            calls += 1
            return payload
        })
        #expect(calls == 3)
        #expect(failed.handle == nil && !failed.loaded && failed.bytes == 0)
        #expect(!FileManager.default.fileExists(atPath: entry.appendingPathExtension("partial").path))
    }

    @Test("A symlink cannot redirect a lookup, a lock or a cache directory")
    func symlinks() throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        let entry = try store(key, payload)
        let original = root.appendingPathComponent("original")
        try files.moveItem(at: entry, to: original)
        let bytes = try Data(contentsOf: original)
        try files.createSymbolicLink(at: entry, withDestinationURL: original)
        _ = try store(key, Data([3]))
        let unchanged = try Data(contentsOf: original)
        #expect(unchanged == bytes)

        let lock = entry.appendingPathExtension("lock")
        try files.removeItem(at: lock)
        try files.createSymbolicLink(at: lock, withDestinationURL: original)
        let alias = root.appendingPathComponent("alias")
        try files.createSymbolicLink(at: alias, withDestinationURL: root)
        for directory in [root, alias.appendingPathComponent("nested")] {
            let result = try ReductionStorage(root: directory).resolve(key: key, accept: { _ in true }, build: { payload })
            #expect(result.handle == nil && !result.loaded)
        }
        #expect(!files.fileExists(atPath: root.appendingPathComponent("nested").path))
    }

    private enum Failure: Error { case validation, discovery }

    @Test("Checker errors propagate and release the key lock")
    func closureFailures() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ReductionStorage(root: root)
        _ = try store(key, payload)
        #expect(throws: Failure.validation) {
            _ = try storage.resolve(key: key, accept: { _ in throw Failure.validation }, build: { payload })
        }
        #expect(throws: Failure.discovery) {
            _ = try storage.resolve(key: key, accept: { _ in false }, build: { throw Failure.discovery })
        }
        let result = try storage.resolve(key: key, accept: { $0 == payload }, build: { nil })
        #expect(result.loaded)
    }
}
