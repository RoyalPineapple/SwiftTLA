#if canImport(os)
import os
#else
import Synchronization
#endif
@testable import SwiftTLA
import Testing

/// A running model takes `#oneOf` as `randomElement()` would, skipping a value a later `#when` refuses. The check tries
/// every value, so each pick is a step the check took.
struct RandomChoiceTests {
    @Test("An isolated value picks an allowed binding and publishes only the chosen output")
    func valuePicks() throws {
        var value = RandomStop()
        try value.step(.drive)
        #expect([1, 2, 4, 5].contains(value.stop))
        #expect(value._said == [.arrived(stop: value.stop)])
    }

    @Test("send picks among the allowed values and never takes a refused one")
    func picksAllowedValues() throws {
        let start = try RandomStop(configuredWith: .init())
        let checked = Set(try start.successors(for: .drive).map(\.stop))
        #expect(checked == [1, 2, 4, 5])
        var taken: Set<Int> = []
        for seed in UInt64(0)..<200 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            let outputs = try machine.send(.drive, using: &generator)
            #expect(outputs == [.arrived(stop: machine.stop)])
            taken.insert(machine.stop)
        }
        #expect(taken == checked)
    }

    @Test("the same seed takes the same steps")
    func seededRunsRepeat() throws {
        func run(seed: UInt64) throws -> [Int] {
            var generator = SeededGenerator(state: seed)
            var machine = try RandomStop(configuredWith: .init())
            return try (0..<20).map { _ in
                try machine.send(.drive, using: &generator)
                return machine.stop
            }
        }
        #expect(try run(seed: 42) == run(seed: 42))
        #expect(try run(seed: 42) != run(seed: 43))
    }

    @MainActor
    @Test("A session handler can enumerate every outcome of an independent machine")
    func sessionGuestSuccessors() throws {
        let start = try RandomStop(configuredWith: .init())
        let guest = try RandomStop(configuredWith: .init())
        var control = start
        var controlSeed = SeededGenerator(state: 42)
        let expected = try control.send(.drive, using: &controlSeed)
        var delivered: [RandomStop.Output] = []
        var rows: [[Int]] = []
        let session = start.connect { output, state in
            delivered.append(output)
            #expect(output == .arrived(stop: state.stop))
            do {
                rows.append(try guest.successors(for: .drive).map(\.stop))
            } catch {
                Issue.record(error)
            }
        }
        var seed = SeededGenerator(state: 42)
        try session.send(.drive, using: &seed)
        #expect(session.machine.stop == control.stop)
        #expect(delivered == expected)
        #expect(rows == [[1, 2, 4, 5]])
    }

    @Test("A guest value step cannot add choices to a raw outcome visitor")
    func visitorGuestStep() throws {
        let start = try RandomStop(configuredWith: .init())
        var saved: [MachineStep<RandomStop>] = []
        try start.visitOutcomes(for: .drive) { event in
            if case .step(let step) = event {
                #expect(step.sender == nil)
                saved.append(step)
                var guest = RepeatedPick()
                try guest.step(.pick)
                #expect(guest.value == 1 || guest.value == 2)
            }
            return true
        }
        #expect(saved.map(\.successor.stop) == [1, 2, 4, 5])
        let scripts = try saved.map { step in try #require(step.recordedBinding().choice) }
        #expect(scripts == [1, 2, 4, 5].map {
            RecordedChoice(taken: [$0 - 1], sizes: [5], values: [.int($0)])
        })
        var delivered = 0
        let found = try start.visitSuccessors(for: .drive) { successor in
            #expect(successor.stop == 1)
            delivered += 1
            return false
        }
        #expect(found)
        #expect(delivered == 1)
    }

    @Test("Guest steps in identity and edge callbacks leave the producer's choice order alone")
    func independentCheckerVisitors() throws {
        let start = try RandomStop(configuredWith: .init())
        var stops: [Int: Int] = [:]
        var edges: [[Int]] = []
        func visitGuest() throws {
            var guest = RepeatedPick()
            try guest.step(.pick)
            #expect(guest.value == 1 || guest.value == 2)
        }
        let result = try CheckerRun.run(initialMachines: [start], maximumStates: 5,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            identity: { machine in
                try visitGuest()
                return machine.stop
            }) { event in
                switch event {
                case .state(let id, let snapshot, _, _, _):
                    stops[id] = snapshot.stop
                case .edge(let source, .drive, let target):
                    try visitGuest()
                    edges.append([try #require(stops[source]), try #require(stops[target])])
                default: break
                }
            }
        #expect(result.completion == .exhausted)
        let allowed = [1, 2, 4, 5]
        #expect(edges == ([0] + allowed).flatMap { source in allowed.map { [source, $0] } })
    }

    @Test("a value the collection lists twice is picked twice as often")
    func repeatedValuesWeigh() throws {
        let start = try RepeatedPick(configuredWith: .init())
        var generator = SeededGenerator(state: 1)
        var ones = 0
        let runs = 3_000
        for _ in 0..<runs {
            var machine = start
            try machine.send(.pick, using: &generator)
            if machine.value == 1 { ones += 1 }
        }
        // 2/3 of 3,000 is 2,000; the bounds are more than five standard deviations wide.
        #expect((1_870...2_130).contains(ones))
    }

    @Test("step picks one of the outcomes the check took; the check's own step still throws")
    func stepPicks() throws {
        let start = try RandomStop(configuredWith: .init())
        let outcomes = Set(try start.successors(for: .drive).map(\.snapshot))
        var picked: Set<RandomStop> = []
        var generator = SeededGenerator(state: 11)
        for _ in 0..<200 {
            var machine = start
            try machine.step(.drive, using: &generator)
            picked.insert(machine.snapshot)

            // Model.step returns the typed reply and leaves outputs for its caller. Commit
            // that same turn as a live session does before comparing checked snapshots.
            var unseeded = start
            switch try unseeded.step(.drive) {
            case .drive:
                #expect(unseeded._said == [.arrived(stop: unseeded.stop)])
            }
            let committed = try RandomStop._ownedProjection(unseeded, binding: .root)
            #expect(committed._said.isEmpty)
            #expect(outcomes.contains(committed.snapshot))
        }
        #expect(picked == outcomes)
        var strict = start
        #expect(throws: GeneratedMachineError.ambiguousAction) { try strict._step(.drive) }
        #expect(strict.snapshot == start.snapshot)
        #expect(strict._said.isEmpty)
    }

    @Test("a seeded step repeats its pick")
    func seededStepRepeats() throws {
        let start = try RandomStop(configuredWith: .init())
        var first = SeededGenerator(state: 3), second = SeededGenerator(state: 3)
        for _ in 0..<20 {
            var a = start, b = start
            try a.step(.drive, using: &first)
            try b.step(.drive, using: &second)
            #expect(a.snapshot == b.snapshot)
        }
    }

    @Test("an actor's process picks its own stop and keeps running")
    func actorProcessPicks() async throws {
        // `Mutex` needs macOS 15; the package supports macOS 14.
        #if canImport(os)
        let arrivals = OSAllocatedUnfairLock<[Int]>(initialState: [])
        #else
        let arrivals = Mutex<[Int]>([])
        #endif
        let van = try await RoamingVan.Actor(machine: RoamingVan(configuredWith: .init()),
                                                      using: SeededGenerator(state: 5)) { output, _, _ in
            if case .arrived(let stop) = output { arrivals.withLock { $0.append(stop) } }
        }
        for _ in 0..<30 { try await van.send(.call) }
        let stops = arrivals.withLock { $0 }
        #expect(stops.count == 30)
        #expect(stops.allSatisfy { (1...5).contains($0) })
        #expect(Set(stops).count > 1)
    }

    @Test("a model with several starts starts from one at random, and a named start still wins")
    func randomStart() async throws {
        var reached: Set<Int> = []
        for seed in UInt64(0)..<200 {
            var generator = SeededGenerator(state: seed)
            reached.insert(try RandomHour(using: &generator).hour)
        }
        #expect(reached == Set(1...12))
        var first = SeededGenerator(state: 9), second = SeededGenerator(state: 9)
        #expect(try RandomHour(using: &first) == RandomHour(using: &second))
        #expect(try RandomHour(validating: .init(hour: 7)).hour == 7)
        let clock = try await RandomHour.Actor()
        #expect((1...12).contains(await clock.state.hour))
    }
}
