import Foundation
@testable import SwiftTLA
import SwiftTLAMacros
import Testing

struct SharedDiscoveryTests {
    private func inDirectory(_ body: (URL, URL) throws -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        try body(folder, folder.appendingPathComponent("discovery"))
    }

    private func writer(in directory: URL, capacity: Int) throws -> SharedDiscovery {
        guard let writer = SharedDiscovery(writing: directory, capacity: capacity) else {
            throw ExplorationError.configurationMismatch
        }
        return writer
    }

    private func reader(in directory: URL) throws -> SharedDiscovery {
        guard let reader = SharedDiscovery(reading: directory) else { throw ExplorationError.configurationMismatch }
        return reader
    }

    @Test("Publication retires the writer and preserves the exact mapped prefix and unmapped suffix")
    func publication() throws {
        var retained: SharedDiscovery.Frozen?
        try inDirectory { directory, file in
            var writer = try writer(in: directory, capacity: 2)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 5, receipt: nil)
            try writer.append(id: 1, source: 0, slot: 7, occurrence: 11, receipt: Data([31, 0, 0xff]))
            try writer.append(id: 2, source: 1, slot: 8, occurrence: 12, receipt: nil)
            let frozen = try writer.finish()
            retained = frozen
            for path in [file, directory.appendingPathComponent("discovery-inputs")] {
                let info = try FileManager.default.attributesOfItem(atPath: path.path)
                let mode = try #require(info[.posixPermissions] as? NSNumber)
                #expect(mode.intValue == 0o400)
            }
            // The test process reads the child's committed prefix and the exact binary receipts.
            let reader = try reader(in: directory)
            #expect(reader.count == 2)
            #expect(reader.entry(1)?.slot == 7)
            #expect(reader.receipt(1) == Data([31, 0, 0xff]))
            #expect(reader.entry(2) == nil)
        }
        // Unlinking the child's files and losing the original value cannot invalidate another projection.
        let graph = try #require(retained)
        retained = nil
        #expect(graph.count == 3)
        #expect(graph.entry(0)?.occurrence == 5)
        #expect(graph.entry(1)?.source == 0)
        #expect(graph.entry(1)?.slot == 7)
        #expect(graph.entry(2)?.source == 1)
        #expect(graph.entry(2)?.occurrence == 12)
        #expect(graph.entry(-1) == nil)
        #expect(graph.entry(3) == nil)
    }

    @Test("An interrupted child leaves a readable unsealed prefix, but a reader cannot publish")
    func interrupted() throws {
        try inDirectory { directory, _ in
            do {
                var writer = try writer(in: directory, capacity: 2)
                try writer.append(id: 0, source: nil, slot: 0, occurrence: 4, receipt: nil)
                try writer.append(id: 1, source: 0, slot: 1, occurrence: 1, receipt: Data([42]))
            }
            let reader = try reader(in: directory)
            #expect(reader.receipt(1) == Data([42]))
            do {
                let reader = try self.reader(in: directory)
                _ = try reader.finish()
                Issue.record("A read-only owner published a writable check")
            } catch ExplorationError.configurationMismatch {}
        }
    }

    #if os(macOS) || os(Linux)
    @Test("Process death exposes only complete incoming slots, even without sealing the writer")
    func killedDuringExploration() async throws {
        let child = await #expect(processExitsWith: .signal(SIGKILL), observing: [\.standardOutputContent]) {
            let id = UUID()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
            func make(_ name: String) throws -> SharedDiscovery {
                let part = folder.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                var writer = try SharedDiscoveryTests().writer(in: part, capacity: 3)
                try writer.append(id: 0, source: nil, slot: 0, occurrence: 4, receipt: nil)
                try writer.append(id: 1, source: nil, slot: 0, occurrence: 7, receipt: nil)
                return writer
            }
            let before = try make("before")
            var after = try make("after")
            try after.append(id: 2, source: 1, slot: 5, occurrence: 9, receipt: Data([2, 1]))
            FileHandle.standardOutput.write(Data(id.uuidString.utf8))
            // The process signal can be pending when kill returns. Never race it to exit(0).
            if kill(getpid(), SIGKILL) == 0 { _ = pause() }
            // Keep both writers open through the signal.
            _ = try before.finish()
            _ = try after.finish()
        }
        let bytes = try #require(child?.standardOutputContent)
        let id = try #require(UUID(uuidString: String(decoding: bytes, as: UTF8.self)))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try reader(in: folder.appendingPathComponent("before"))
        let after = try reader(in: folder.appendingPathComponent("after"))
        #expect(before.count == 2 && before.entry(2) == nil)
        #expect(after.count == 3 && after.entry(1)?.occurrence == 7)
        #expect(after.entry(2)?.source == 1 && after.entry(2)?.slot == 5)
        #expect(after.entry(2)?.occurrence == 9 && after.receipt(2) == Data([2, 1]))
    }
    #endif

    private struct Recorder: CheckSiteRecorder {
        func startingInitial() {}
        func startingChoice(_ selected: Int, of count: Int) {}
        let directory: URL
        func beginSearch(retaining: Bool) -> URL? { retaining ? directory : nil }
        func source(_ id: Int) {}
        func site(_ phase: String) {}
        func invariant(_ name: String, at location: AuthoredBranchLocation?) {}
        func action(_ value: (any Sendable)?, at source: Int) {}
        func finishedAction(on machine: Any.Type) {}
        func fairness(_ names: [String]) {}
        func temporal(_ property: any Sendable, at id: Int?) {}
    }

    @Test("One live and two frozen readers follow the selected root, physical slot and unmapped suffix",
          arguments: [false, true])
    func ownedIndex(mapped: Bool) throws {
        try inDirectory { directory, file in
            let machine = try ExactExplorationCounter(validating: .init(value: 0))
            let recorder = mapped ? Recorder(directory: directory) : nil
            let frozen = try CheckBreadcrumbs.$current.withValue(recorder) {
                var writer = Discovery.Writer(maximumStates: 3, directory: CheckBreadcrumbs.current?.beginSearch(retaining: true))
                for id in 0...3 {
                    try writer.append(id: id, source: id < 2 ? nil : id - 1, slot: id < 2 ? 0 : id + 2,
                                      occurrence: id + 5, receipt: DiscoveryReceipt.encode(
                                        machine: machine, action: id < 2 ? nil : .advance, occurrence: id + 5,
                                        choice: id < 2 ? nil : RecordedChoice(taken: [], sizes: []), target: machine.snapshot))
                }
                let trace = try writer.prefix(endingAt: 3, root: { $0 == 1 }, edge: { $1 == $2 + 2 })
                #expect(trace.path == [2, 3, 4])
                #expect(trace.edges == [4, 5])
                return try writer.finish()
            }
            #expect(frozen.count == 4)
            #expect(FileManager.default.fileExists(atPath: file.path) == mapped)
            if mapped {
                let (receipts, complete) = try DiscoveryReceipt.path(in: directory, source: 2)
                #expect(complete)
                #expect(receipts.map(\.occurrence) == [6, 7])
                #expect(receipts[0].call == nil)
                #expect(receipts[1].call != nil)
                #expect(throws: ExplorationError.traceTargetNotReachable) {
                    try DiscoveryReceipt.path(in: directory, source: 3)
                }
            }
            let again = frozen
            for index in [frozen, again] {
                #expect(try index.predecessor(1) == nil)
                #expect(try index.predecessor(2)?.source == 1)
                #expect(try index.predecessor(3)?.slot == 5)
                let trace = try index.prefix(endingAt: 3, root: { $0 == 1 }, edge: { $1 == $2 + 2 })
                #expect(trace.path == [2, 3, 4])
                #expect(trace.edges == [4, 5])
                #expect(throws: ExplorationError.configurationMismatch) {
                    try index.prefix(endingAt: 3, root: { _ in true }, edge: { _, slot, _ in slot != 4 })
                }
                #expect(throws: ExplorationError.traceTargetNotReachable) {
                    try index.prefix(endingAt: 3, root: { $0 == 0 }, edge: { _, _, _ in true })
                }
            }
            for missing in [-1, 4, Int.max] {
                #expect(throws: ExplorationError.traceTargetNotReachable) { try frozen.predecessor(missing) }
            }
            #expect(Discovery().count == 0)
        }
    }

    @Test("The reader sees only the committed prefix and the exact binary receipts")
    func committedRows() throws {
        try inDirectory { directory, file in
            var writer = try writer(in: directory, capacity: 4)
            if let _ = SharedDiscovery(writing: directory, capacity: 4) { Issue.record("Replaced an existing file") }
            let mode = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)
            #expect(mode.intValue == 0o600)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 5, receipt: nil)
            try writer.append(id: 1, source: nil, slot: 0, occurrence: 9, receipt: Data())
            try writer.append(id: 2, source: 0, slot: 7, occurrence: 11, receipt: Data([0, 0xff, 0, 1]))
            var reader = try reader(in: directory)
            #expect(reader.count == 3)
            #expect(reader.entry(0)?.source == nil)
            #expect(reader.entry(0)?.slot == 0)
            #expect(reader.entry(0)?.occurrence == 5)
            #expect(reader.receipt(0) == nil)
            #expect(reader.receipt(1) == Data())
            #expect(reader.entry(2)?.source == 0)
            #expect(reader.entry(2)?.slot == 7)
            #expect(reader.entry(2)?.occurrence == 11)
            #expect(reader.receipt(2) == Data([0, 0xff, 0, 1]))
            #expect(reader.entry(3) == nil)
            #expect(reader.entry(-1) == nil)
            #expect(reader.receipt(Int.max) == nil)
            #expect(throws: ExplorationError.configurationMismatch) {
                try reader.append(id: 3, source: 2, slot: 9, occurrence: 2, receipt: nil)
            }
        }
    }

    @Test("Bad indices, a missing incoming action and zero occurrences never publish a row")
    func invalidIndex() throws {
        try inDirectory { directory, file in
            for limit in [Int.min, -1, 0, 2_097_153, Int.max] {
                if let _ = SharedDiscovery(writing: directory, capacity: limit) { Issue.record("Accepted an invalid limit") }
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
            var writer = try writer(in: directory, capacity: 2)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            let invalid = [(0, 0, 1, 1), (2, 0, 1, 1), (1, -1, 1, 1), (1, 1, 1, 1), (1, 0, 0, 1), (1, 0, 1, 0)]
            for (id, source, slot, occurrence) in invalid {
                #expect(throws: ExplorationError.configurationMismatch) {
                    try writer.append(id: id, source: source, slot: slot, occurrence: occurrence, receipt: nil)
                }
            }
            #expect(throws: ExplorationError.configurationMismatch) {
                try writer.append(id: 1, source: nil, slot: 1, occurrence: 1, receipt: nil)
            }
            #expect(writer.count == 1)
            try writer.append(id: 1, source: 0, slot: Int.max, occurrence: Int.max, receipt: nil)
            #expect(writer.entry(1)?.slot == Int.max)
        }
    }

    @Test("Capacity affects crash evidence alone. A normal witness can cross the mapped boundary.")
    func retainedSuffix() throws {
        try inDirectory { directory, _ in
            var writer = try writer(in: directory, capacity: 2)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            try writer.append(id: 1, source: 0, slot: 2, occurrence: 2, receipt: Data([1]))
            let beyondCapacity = !writer.acceptsReceipts
            #expect(beyondCapacity)
            try writer.append(id: 2, source: 1, slot: 5, occurrence: 8, receipt: Data([2]))
            try writer.append(id: 3, source: 2, slot: 7, occurrence: 11, receipt: nil)
            #expect(writer.count == 4)
            #expect(writer.entry(2)?.source == 1)
            #expect(writer.entry(2)?.slot == 5)
            #expect(writer.entry(3)?.source == 2)
            #expect(writer.entry(3)?.occurrence == 11)
            #expect(writer.receipt(2) == nil)
            let reader = try reader(in: directory)
            #expect(reader.count == 2)
            #expect(reader.entry(2) == nil)
            #expect(reader.receipt(1) == Data([1]))
        }
    }

    @Test("A million-state budget reserves only small pages, and rows survive both mappings growing")
    func growsOnDemand() throws {
        try inDirectory { directory, file in
            let inputs = directory.appendingPathComponent("discovery-inputs")
            func size(_ path: URL) throws -> Int {
                let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
                return try #require(attributes[.size] as? NSNumber).intValue
            }
            var writer = try writer(in: directory, capacity: 1_000_000)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            #expect(try size(file) <= 4096)
            #expect(try size(inputs) == 0)
            for i in 1...400 {
                try writer.append(id: i, source: i - 1, slot: i, occurrence: 1, receipt: Data(repeating: UInt8(i % 255), count: 100))
            }
            #expect(try size(file) <= 32 * 1024)
            #expect(try size(inputs) <= 64 * 1024)
            let reader = try reader(in: directory)
            #expect(reader.count == 401)
            for i in [1, 101, 102, 204, 400] {
                #expect(reader.entry(i)?.source == i - 1)
                #expect(reader.receipt(i) == Data(repeating: UInt8(i % 255), count: 100))
            }
        }
    }

    @Test("Unavailable receipt storage never displaces the checker's parent links")
    func unavailableReceipts() throws {
        try inDirectory { directory, _ in
            let path = directory.appendingPathComponent("discovery-inputs")
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            var writer = try writer(in: directory, capacity: 3)
            let missingInputs = !writer.acceptsReceipts
            #expect(missingInputs)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            try writer.append(id: 1, source: 0, slot: 1, occurrence: 2, receipt: Data([3]))
            #expect(writer.entry(1)?.source == 0)
            #expect(writer.receipt(1) == nil)
            let reader = try reader(in: directory)
            #expect(reader.entry(1)?.occurrence == 2)
        }
    }

    @Test("Oversized receipts lose their payload alone and leave room for later evidence")
    func oversizedReceipt() throws {
        try inDirectory { directory, _ in
            var writer = try writer(in: directory, capacity: 3)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            try writer.append(id: 1, source: 0, slot: 10, occurrence: 2, receipt: Data(count: 8 * 1024 * 1024 + 1))
            try writer.append(id: 2, source: 1, slot: 11, occurrence: 1, receipt: Data([44]))
            let reader = try reader(in: directory)
            #expect(reader.count == 3)
            #expect(reader.entry(1)?.source == 0)
            #expect(reader.entry(1)?.occurrence == 2)
            #expect(reader.receipt(1) == nil)
            #expect(reader.entry(2)?.source == 1)
            #expect(reader.receipt(2) == Data([44]))
        }
    }

    @Test("Filling the receipt pool to its exact boundary still publishes subsequent predecessor rows")
    func fullReceiptPool() throws {
        try inDirectory { directory, _ in
            var writer = try writer(in: directory, capacity: 4)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            try writer.append(id: 1, source: 0, slot: 1, occurrence: 1, receipt: Data(count: 8 * 1024 * 1024 - 1))
            let oneByteLeft = writer.acceptsReceipts
            #expect(oneByteLeft)
            try writer.append(id: 2, source: 1, slot: 2, occurrence: 1, receipt: Data([31]))
            let full = !writer.acceptsReceipts
            #expect(full)
            try writer.append(id: 3, source: 2, slot: 3, occurrence: 1, receipt: Data([32]))
            let reader = try reader(in: directory)
            #expect(reader.count == 4)
            #expect(reader.receipt(2) == Data([31]))
            #expect(reader.entry(3)?.source == 2)
            #expect(reader.receipt(3) == nil)
        }
    }

    @Test("A truncated file or a torn commit cannot be a path", arguments: [0, 16, 23])
    func truncated(length: Int) throws {
        try inDirectory { directory, file in
            var writer = try writer(in: directory, capacity: 2)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(length))
            if let _ = SharedDiscovery(reading: directory) { Issue.record("Accepted a corrupt discovery file") }
        }
    }

    @Test("A corrupt occurrence, extent or payload cannot be returned as replay evidence", arguments: [16, 88, 96, 104, 112, 120])
    func corrupt(offset: Int) throws {
        try inDirectory { directory, file in
            var writer = try writer(in: directory, capacity: 2)
            try writer.append(id: 0, source: nil, slot: 0, occurrence: 1, receipt: nil)
            try writer.append(id: 1, source: 0, slot: 1, occurrence: 1, receipt: Data([0, 1]))
            let corruptReceipt = offset == 24 + 96
            let target = corruptReceipt ? directory.appendingPathComponent("discovery-inputs") : file
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            let position = corruptReceipt ? 0 : offset
            let bytes = try Data(contentsOf: target)
            try handle.seek(toOffset: UInt64(position))
            try handle.write(contentsOf: Data([bytes[position] ^ 1]))
            if let reader = SharedDiscovery(reading: directory) {
                #expect(reader.entry(1) == nil)
                #expect(reader.receipt(1) == nil)
            }
        }
    }

    @Test("A symlink cannot redirect a read, creation or cleanup")
    func refusesLink() throws {
        try inDirectory { directory, file in
            let other = directory.appendingPathComponent("existing")
            try Data([42]).write(to: other)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
            if let _ = SharedDiscovery(writing: directory, capacity: 1) { Issue.record("Followed a symlink") }
            if let _ = SharedDiscovery(reading: directory) { Issue.record("Accepted a corrupt discovery file") }
            #expect(try Data(contentsOf: other) == Data([42]))
        }
    }
}

@TLAModel
private struct DiscoveryCuts {
    private(set) var value: Int = #anyOf([1, 2])

    @Action mutating func move() throws {
        if value == 2 {
            let slot = try #oneOf([7, 8])
            value += slot - slot + 1
        } else if value > 2 {
            value += 1
        }
    }
}

extension SharedDiscoveryTests {
    private enum Interruption: Error { case requested }


    @Test("Encoding a missing incoming choice cannot take a binding from an unrelated active step")
    func unrelatedBinding() throws {
        let start = try #require(DiscoveryCuts.initialMachines().first)
        var bindings: [Int] = []
        try _forEachAuthoredSuccessor(of: 0, { value, choices, _ in
            value = try _oneOf([7, 8], choices: choices)
        }, { picked, choices in
            bindings.append(picked)
            let current = try #require(choices.recorded())
            #expect(current.values == [.int(picked)])
            let receipt = TurnReceipt(taken: [], inside: nil, outputs: [])
            #expect(receipt.choice == nil)
            let missing = DiscoveryReceipt.encode(machine: start, action: .move, occurrence: 1, target: start.snapshot)
            #expect(missing == nil)
            let supplied = RecordedChoice(taken: [], sizes: [])
            let data = try #require(DiscoveryReceipt.encode(machine: start, action: .move, occurrence: 1,
                choice: supplied, target: start.snapshot))
            let saved = try PropertyListDecoder().decode(DiscoveryReceipt.self, from: data)
            #expect(saved.choice == supplied)
        })
        #expect(bindings == [7, 8])
    }

    @Test("The same script must reproduce the archived target, output order and reply")
    func boundEffects() throws {
        let states = try DiscoveryCuts.initialMachines()
        try #require(states.count == 2)
        let first = TransitionEffectObservation(1, named: "first", fields: [.init("value", 1)])
        let last = TransitionEffectObservation(2, named: "last", fields: [.init("value", 2)])
        func report(_ outputs: [TransitionEffectObservation], reply: TransitionEffectObservation) -> TurnReceipt {
            TurnReceipt(taken: [], inside: nil, outputs: outputs, reply: reply)
        }
        let original = report([first, last], reply: last)
        let encoded = try #require(DiscoveryReceipt.encode(machine: states[0], action: .move, occurrence: 1,
            choice: .init(taken: [], sizes: []), target: states[0].snapshot, receipt: original))
        let receipt = try PropertyListDecoder().decode(DiscoveryReceipt.self, from: encoded)
        #expect(try receipt.matches(states[0], receipt: original))
        #expect(try !receipt.matches(states[1], receipt: original))
        #expect(try !receipt.matches(states[0], receipt: report([last, first], reply: last)))
        #expect(try !receipt.matches(states[0], receipt: report([first, last], reply: first)))
    }

    private static func collect(to cut: Int, in directory: URL, interrupt: () throws -> Void) throws -> [Int] {
        var targets: [Int] = []
        let starts = try DiscoveryCuts.initialMachines()
        guard starts.map(\.value) == [1, 2] else { throw ExplorationError.configurationMismatch }
        do {
            _ = try CheckBreadcrumbs.$current.withValue(Recorder(directory: directory)) {
                try CheckerRun.validate(initialMachines: starts, maximumStates: 6,
                    checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
                    stopOnReachability: false, fairness: [], retaining: true, identity: { candidate, _ in
                        let value = candidate.value
                        // A repeat and a VIEW redirect never announce a new state.
                        let attempt = targets.count * 3
                        if cut == 0 || (value >= 3 && (cut == attempt ||
                            (cut == attempt + 1 && (attempt == 6 || attempt == 12)))) {
                            try interrupt()
                        }
                        return value == 5 ? 3 : value
                    }, observe: { observation in
                        switch observation.event {
                        case .state(let id, _, _, _, _):
                            if (cut == 1 && id == 0) || (cut == 4 && id == 2) || (cut == 10 && id == 3) {
                                try interrupt()
                            }
                        case .edge(_, _, let target):
                            targets.append(target + 1)
                            if cut == targets.count * 3 - 1 { try interrupt() }
                        default: break
                        }
                    })
            }
            #expect(cut == 15)
        } catch Interruption.requested {}
        return targets
    }

    #if os(macOS) || os(Linux)
    private static func killed(at cut: Int) throws {
        let id = UUID()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        _ = try collect(to: cut, in: folder) {
            FileHandle.standardOutput.write(Data(id.uuidString.utf8))
            if kill(getpid(), SIGKILL) == 0 { _ = pause() }
            throw Interruption.requested
        }
    }

    @Test("The checker survives process death between announcing and retaining a successor")
    func killedAtRetain() async throws {
        let before = await #expect(processExitsWith: .signal(SIGKILL), observing: [\.standardOutputContent]) {
            try SharedDiscoveryTests.killed(at: 4)
        }
        let after = await #expect(processExitsWith: .signal(SIGKILL), observing: [\.standardOutputContent]) {
            try SharedDiscoveryTests.killed(at: 5)
        }
        for (result, count) in [(before, 2), (after, 3)] {
            let bytes = try #require(result?.standardOutputContent)
            let id = try #require(UUID(uuidString: String(decoding: bytes, as: UTF8.self)))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let rows = try reader(in: directory)
            #expect(rows.count == count)
            if count == 2 {
                #expect(rows.entry(2) == nil)
            } else {
                #expect(rows.entry(2)?.source == 1 && rows.entry(2)?.slot == 2)
                let (path, complete) = try DiscoveryReceipt.path(in: directory, source: 2)
                #expect(complete && path.last?.choice?.values == [.int(7)])
            }
        }
    }
    #endif

    // CrashPrefix.tla. Root one has an unrelated slot. Two choices lead to the
    // same third vertex. The raw fifth value is redirected back to that vertex.
    @Test("Only retained occurrences become ancestors across all discovery cuts", arguments: 0...15)
    func discoveryCuts(cut: Int) throws {
        try inDirectory { directory, _ in
            let targets = try Self.collect(to: cut, in: directory) { throw Interruption.requested }
            #expect(targets == Array([1, 3, 3, 4, 3].prefix(min(5, (cut + 1) / 3))))
            let rows = try reader(in: directory)
            let count = [1, 2, 5, 11].filter { cut >= $0 }.count
            try #require(rows.count == count)
            guard cut >= 2 else { return }
            let trace = try Discovery.recorded(in: rows, source: count - 1)
            #expect(trace.path == Array(2...count))
            #expect(trace.edges == Array([2, 4].prefix(count - 2)))
            let (path, complete) = try DiscoveryReceipt.path(in: directory, source: count - 1)
            try #require(complete && path.count == count - 1)
            #expect(path.first?.occurrence == 2)
            if cut >= 5 { #expect(path[1].choice?.values == [.int(7)]) }
        }
    }
}
