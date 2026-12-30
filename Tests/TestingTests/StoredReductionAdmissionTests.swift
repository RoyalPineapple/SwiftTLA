@testable import CheckFixtures
import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

/// A stored reduction is used only for the code that runs now and only when every row it holds is what that code
/// does: the same observations, the same refusals and the same edges.
struct StoredReductionAdmissionTests {
    private typealias Machine = _CheckedSubject<TripleScopeStore>

    #if os(Linux)
    /// The system library and the loader are mapped above everything else, so they are the last lines of the
    /// kernel's list. A reader that stops after the first page misses them, and two runs of one build then differ.
    @Test func `The running code includes the last file mapped`() throws {
        let files = try #require(ReductionIdentity.executableFiles())
        #expect(files.contains { $0.hasSuffix("/libc.so.6") })
        #expect(files.contains { $0.contains("/ld-linux") })
    }
    #endif

    /// Every entry the store reads is first changed by `edit`, as if another build or a damaged writer had written it.
    private struct Rewritten: LinkedReductionStore {
        let storage: ReductionStorage
        let edit: @Sendable (Data) throws -> Data

        func digest(_ behavior: Data) -> String { storage.digest(behavior) }

        func resolveBatch(keys: [Data?], accept: ([(Int, Data)]) throws -> Set<Int>, build: ([Int]) throws -> [Int: Data]) throws
            -> [(handle: String?, loaded: Bool, bytes: Int)] {
            try storage.resolveBatch(keys: keys, accept: { entries in
                try accept(entries.map { ($0.0, try edit($0.1)) })
            }, build: build)
        }
    }

    /// The entry with the code named in its key replaced, byte for byte.
    private static func builtBy(_ code: String) -> @Sendable (Data) throws -> Data {
        { entry in
            let payload = try #require(JSONSerialization.jsonObject(with: entry) as? [String: Any])
            let encodedKey = try #require(payload["key"] as? String)
            let keyData = try #require(Data(base64Encoded: encodedKey))
            let key = try #require(String(data: keyData, encoding: .utf8))
            let running = try #require(ReductionIdentity.runningCode)
            try #require(key.contains("\"code\":\"\(running)\""), "The stored key does not name the running code")
            let changed = Data(key.replacingOccurrences(of: running, with: code).utf8).base64EncodedString()
            // JSONEncoder writes `/` in a string as `\/`.
            func escaped(_ text: String) -> String { text.replacingOccurrences(of: "/", with: "\\/") }
            let text = try #require(String(data: entry, encoding: .utf8))
            try #require(text.contains(escaped(encodedKey)))
            return Data(text.replacingOccurrences(of: escaped(encodedKey), with: escaped(changed)).utf8)
        }
    }

    /// The entry with each stored row changed by `change`. The key stays as written.
    private static func rows(_ change: @escaping @Sendable (inout [String: Any]) -> Void) -> @Sendable (Data) throws -> Data {
        { entry in
            var payload = try #require(JSONSerialization.jsonObject(with: entry) as? [String: Any])
            var archive = try #require(payload["archive"] as? [String: Any])
            var rows = try #require(archive["rows"] as? [[String: Any]])
            for index in rows.indices { change(&rows[index]) }
            archive["rows"] = rows
            payload["archive"] = archive
            return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        }
    }

    private func nodes() throws -> [LinkedNode] {
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let goal = try #require(Machine.Property.allCases.first { Machine.formalPropertyNames[$0] == "allWin" })
        let selection = Set(Machine.Property.allCases.enumerated().compactMap { $0.element == goal ? $0.offset : nil })
        return try root.topology(starts.map(\.snapshot), selection: selection, prefix: "")
    }

    /// Builds every entry cold, then reads them through `edit` and returns whether each was used.
    private func reread(_ edit: @escaping @Sendable (Data) throws -> Data) throws -> [Bool] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let nodes = try nodes()
        let cold = try LinkedSearch(nodes, storage: storage).roles.compactMap(\.reduction)
        try #require(!cold.isEmpty && cold.allSatisfy { !$0.loaded })
        let warm = try LinkedSearch(nodes, storage: Rewritten(storage: storage, edit: edit)).roles.compactMap(\.reduction)
        try #require(warm.count == cold.count)
        return warm.map(\.loaded)
    }

    /// The entry with linked classes 0 and 1 merged into one, and later classes renumbered to stay contiguous.
    private static func mergedClasses(_ entry: Data) throws -> Data {
        var payload = try #require(JSONSerialization.jsonObject(with: entry) as? [String: Any])
        var archive = try #require(payload["archive"] as? [String: Any])
        let mapping = try #require(archive["mapping"] as? [Int])
        archive["mapping"] = mapping.map { $0 == 0 ? 0 : $0 - 1 }
        payload["archive"] = archive
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    @Test("A stored relation that merges distinct classes is refused and the check builds its own")
    func mergedClassesRefused() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let nodes = try nodes()
        let cold = try LinkedSearch(nodes, storage: storage).roles.compactMap(\.reduction)
        try #require(cold.contains { $0.classes > 1 }, "No stored reduction has two classes to merge")
        // Restore explores every row again, so the merged relation is checked against the live graph: an
        // observation or an edge of one merged state is not the other's, and the entry is not used.
        let corrupt = try LinkedSearch(nodes, storage: Rewritten(storage: storage, edit: Self.mergedClasses))
            .roles.compactMap(\.reduction)
        for (built, read) in zip(cold, corrupt) where built.classes > 1 {
            #expect(!read.loaded, "\(String(describing: read.handle)) used a relation with merged classes")
            #expect(read.built == built.built && read.classes == built.classes)
        }
    }

    /// Cancels the reading task in the middle of reading the store, and records what the checker's reading did.
    private final class CancellingStore: LinkedReductionStore, Sendable {
        let storage: ReductionStorage
        #if canImport(os)
        private let left = OSAllocatedUnfairLock(initialState: false)
        #else
        private let left = Mutex(false)
        #endif
        var cancellationLeftReading: Bool { left.withLock { $0 } }

        init(_ storage: ReductionStorage) { self.storage = storage }

        func digest(_ behavior: Data) -> String { storage.digest(behavior) }

        func resolveBatch(keys: [Data?], accept: ([(Int, Data)]) throws -> Set<Int>, build: ([Int]) throws -> [Int: Data]) throws
            -> [(handle: String?, loaded: Bool, bytes: Int)] {
            try storage.resolveBatch(keys: keys, accept: { entries in
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    return try accept(entries)
                } catch is CancellationError {
                    left.withLock { $0 = true }
                    throw CancellationError()
                }
            }, build: build)
        }
    }

    @Test("Cancellation while a stored entry is restored leaves the restore")
    func cancelledRestore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let nodes = try nodes()
        _ = try LinkedSearch(nodes, storage: storage)
        let store = CancellingStore(storage)
        let task = Task { try LinkedSearch(nodes, storage: store) }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(store.cancellationLeftReading)
    }

    @Test("The running code has one identity in a process")
    func stable() throws {
        let code = try #require(ReductionIdentity.runningCode)
        #expect(code.utf8.count == 64)
        #expect(ReductionIdentity.runningCode == code)
    }

    @Test("An entry from the same code is used and one from other code is rebuilt")
    func otherCode() throws {
        let code = try #require(ReductionIdentity.runningCode)
        #expect(try reread(Self.builtBy(code)).allSatisfy { $0 })
        #expect(try reread(Self.builtBy(String(repeating: "0", count: 64))).allSatisfy { !$0 })
    }

    @Test("An entry that only rewrites its rows' text is used")
    func unchangedRows() throws {
        #expect(try reread(Self.rows { _ in }).allSatisfy { $0 })
    }

    @Test("An entry whose rows refuse an input the running code takes is rebuilt")
    func inventedRefusal() throws {
        let used = try reread(Self.rows { row in
            var refused = row["refused"] as? [[String: Any]] ?? []
            guard !refused.contains(where: { $0["name"] as? String == "reserve" }) else { return }
            refused.append(["name": "reserve", "arguments": [Any]()])
            refused.sort { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
            row["refused"] = refused
        })
        #expect(used.allSatisfy { !$0 })
    }

    @Test("An entry whose rows lack an edge the running code takes is rebuilt")
    func missingEdge() throws {
        let used = try reread(Self.rows { row in
            guard var edges = row["edges"] as? [[String: Any]], edges.count > 1 else { return }
            edges.removeLast()
            row["edges"] = edges
        })
        #expect(used.allSatisfy { !$0 })
    }

    @Test("a linked member's classes read from the cache say so, and built ones do not")
    func cachedClasses() {
        func scope(_ name: String, loaded: Bool) -> LinkedCheckScope {
            let receipt = LinkedReductionSummary(handle: name + ".reduction", behavior: nil, loaded: loaded, built: !loaded,
                partitioned: false, bytes: 1, states: 3, edges: 2, classes: 2, operations: nil)
            return LinkedCheckScope(name: name, states: 3, edges: 2, classes: 2, fallback: nil, dependencies: [], producers: [],
                handler: nil, capacity: 1, outboxCapacity: 1, operations: nil, reduction: receipt)
        }
        var report = SwiftTLATesting.CheckReport(model: "Store", outcome: SwiftTLATesting.CheckReport.Outcome.held, claims: [:], claimsLeftOut: [], constraintsApplied: [],
            fairnessAssumed: [], maximumStates: 1_000_000, distinctStates: 4, transitions: 4, depth: 4, trace: nil, witnesses: [:])
        report.linkedRoles = [scope("left", loaded: true), scope("right", loaded: false)]
        #expect(report.description.contains("""
            Linked members
              left · 3 local states · 2 interactions · capacity 1 · 2 validated classes, loaded from cache
              right · 3 local states · 2 interactions · capacity 1 · 2 validated classes
            """))
    }
}
