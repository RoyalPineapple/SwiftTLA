@testable import CheckFixtures
import Foundation
@testable import SwiftTLA
import Testing

struct RecordedInitialStateTests {
    private struct Recorder: CheckSiteRecorder {
        enum Event: Equatable, Sendable {
            case begin
            case binding(Int, Int)
        }

        let events = Locked<[Event]>([])
        func startingInitial() { record(.begin) }
        func startingChoice(_ selected: Int, of count: Int) { record(.binding(selected, count)) }
        let directory: URL
        /// Also writes each event to standard output, where a parent process reads those a trap leaves behind.
        var echoes = false

        private func record(_ event: Event) {
            events.withLock { $0.append(event) }
            guard echoes else { return }
            let line = switch event {
            case .begin: "begin\n"
            case .binding(let selected, let count): "binding \(selected) \(count)\n"
            }
            FileHandle.standardOutput.write(Data(line.utf8))
        }
        func beginSearch(retaining: Bool) -> URL? { retaining ? directory : nil }
        func source(_ id: Int) {}
        func site(_ phase: String) {}
        func invariant(_ name: String, at location: AuthoredBranchLocation?) {}
        func action(_ value: (any Sendable)?, at source: Int) {}
        func finishedAction(on machine: Any.Type) {}
        func fairness(_ names: [String]) {}
        func temporal(_ property: any Sendable, at id: Int?) {}
    }

    @Test("Linked aliases share one start choice pair and independent receivers form the ordered product")
    func linkedStartBindings() throws {
        let choices: [Recorder.Event] = [
            .binding(0, 2), .binding(0, 2), .binding(0, 2), .binding(1, 2),
            .binding(1, 2), .binding(0, 2), .binding(1, 2), .binding(1, 2)
        ]
        func check<Spec: SystemSpecification>(
            _ starts: () throws -> [SystemSnapshot<Spec>], picks: [Recorder.Event], rows: [[Int]],
            reader: (Spec.Model) -> StartPairReader
        ) throws {
            let recorder = Recorder(directory: FileManager.default.temporaryDirectory)
            try CheckBreadcrumbs.$current.withValue(recorder) {
                let roots = try starts()
                try #require(roots.count == rows.count)
                let events = recorder.events.withLock { $0 }
                #expect(events.filter { $0 != .begin } == picks)
                for (root, expected) in zip(roots, rows) {
                    var cursor = root
                    // Each call queues, serves and returns. The final turn completes the process.
                    for _ in 0..<7 {
                        let steps = try cursor.steps()
                        try #require(steps.count == 1)
                        cursor = steps[0].successor
                    }
                    let done = reader(try cursor._systemModelForStep())
                    #expect(done.finished)
                    #expect([done.first, done.second] == expected)
                    #expect(try cursor.steps().isEmpty)
                }
                let after = recorder.events.withLock { $0 }
                #expect(after == events)
            }
        }
        try check(
            { try _CheckedSubject<SharedStartPair>.initialMachines() },
            picks: choices, rows: (0..<4).map { [$0, $0] }, reader: { $0.reader }
        )
        try check(
            { try _CheckedSubject<IndependentStartPairs>.initialMachines() },
            picks: choices + choices, rows: (0..<16).map { [$0 / 4, $0 % 4] }, reader: { $0.reader }
        )
    }

    #if os(macOS) || os(Linux)
    @Test("The start stops at the first faulting binding even when a sibling succeeded")
    func stopsAtFirstFault() async throws {
        // Prefix 0 also binds the singleton second offer. Prefix 1 traps while
        // computing that offer, before it can bind anything or advance to 2.
        let first = try await #require(processExitsWith: .failure, observing: [\.standardOutputContent]) {
            RecordedInitialStateTests.startChecked(order: [1, 0])
        }
        #expect(Self.events(first) == ["begin", "binding 0 2"])
        let second = try await #require(processExitsWith: .failure, observing: [\.standardOutputContent]) {
            RecordedInitialStateTests.startChecked(order: [0, 1])
        }
        #expect(Self.events(second) == ["begin", "binding 0 2", "binding 0 1", "begin", "binding 1 2"])
        let third = try await #require(processExitsWith: .failure, observing: [\.standardOutputContent]) {
            RecordedInitialStateTests.startChecked(order: [0, 1, 2])
        }
        #expect(Self.events(third) == ["begin", "binding 0 3", "binding 0 1", "begin", "binding 1 3"])
    }

    fileprivate static func startChecked(order: [Int]) {
        var recorder = Recorder(directory: FileManager.default.temporaryDirectory)
        recorder.echoes = true
        _ = try? CheckBreadcrumbs.$current.withValue(recorder) {
            try CheckedOfferStart.initialMachines(configuration: .init(order: order))
        }
    }

    private static func events(_ child: ExitTest.Result) -> [String] {
        String(decoding: child.standardOutputContent, as: UTF8.self).split(separator: "\n").map(String.init)
    }
    #endif

    @Test("An empty inner offer skips just that prefix and leaves no stale second pick")
    func skipsEmptyPrefix() throws {
        let recorder = Recorder(directory: FileManager.default.temporaryDirectory)
        let starts = try CheckBreadcrumbs.$current.withValue(recorder) {
            try DependentEmptyStart.initialMachines()
        }
        #expect(starts.map { [$0.bound, $0.value] } == [[2, 0], [2, 1], [1, 0]])
        let expected: [Recorder.Event] = [
            .begin, .binding(0, 3),
            .begin, .binding(1, 3), .binding(0, 2),
            .begin, .binding(1, 3), .binding(1, 2),
            .begin, .binding(2, 3), .binding(0, 1)
        ]
        let observed = recorder.events.withLock { $0 }
        #expect(observed == expected)
    }

    @Test("The selected root uses its recorded bindings even when the ordinal exceeds the admitted count")
    func selectedReceipt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = try DividingStartModel(validating: .init(divisor: 1, quotient: 1, steps: 0))
        try CheckBreadcrumbs.$current.withValue(Recorder(directory: directory)) {
            var discovery = Discovery.Writer(maximumStates: 1, directory: CheckBreadcrumbs.current?.beginSearch(retaining: true))
            try discovery.append(id: 0, source: nil, slot: 0, occurrence: 2,
                                 receipt: DiscoveryReceipt.encode(machine: root, action: nil, occurrence: 2, target: root.snapshot))
        }
        let (path, complete) = try DiscoveryReceipt.path(in: directory, source: 0)
        #expect(complete)
        let bytes = try PropertyListEncoder().encode(path)
        let recorded = try PropertyListDecoder().decode([DiscoveryReceipt].self, from: bytes)
        let first = try #require(recorded.first)
        #expect(first.occurrence == 2)
        let saved = try #require(try first.start)
        let expected = try root.formalProjection(of: root.snapshot)
        #expect(saved == expected)
        let selected = try #require(try DividingStartModel._recordedInitial(saved))
        #expect(selected.snapshot == root.snapshot)
    }

    @Test("Recovery selects one typed start even when a sibling divides by zero")
    func selectedOnly() throws {
        typealias Machine = DividingStartModel
        var root = try Machine(validating: .init(divisor: 1, quotient: 1, steps: 0))
        let saved = try root.formalProjection(of: root.snapshot)
        let selected = try #require(try Machine._recordedInitial(saved))
        #expect(selected.snapshot == root.snapshot)
        #expect(try Machine._recordedInitial(.init(validating: [])) == nil)

        try root.step(.step)
        let later = try root.formalProjection(of: root.snapshot)
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Machine._recordedInitial(later) }
    }
}
