#if canImport(os)
import os
#else
import Synchronization
#endif
import SwiftTLA
import Testing

/// A running model takes `#oneOf` as `randomElement()` would, skipping a value a later `#when` refuses. The check tries
/// every value, so each pick is a step the check took.
struct RandomChoiceTests {
    @Test("send picks among the allowed values and never takes a refused one")
    func picksAllowedValues() throws {
        let start = try RandomStop.Machine.makeMachine()
        let checked = Set(try start.successors(for: .drive).map(\.state.stop))
        #expect(checked == [1, 2, 4, 5])
        var taken: Set<Int> = []
        for seed in UInt64(0)..<200 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            let outputs = try machine.send(.drive, using: &generator)
            #expect(outputs == [.arrived(stop: machine.state.stop)])
            taken.insert(machine.state.stop)
        }
        #expect(taken == checked)
    }

    @Test("the same seed takes the same steps")
    func seededRunsRepeat() throws {
        func run(seed: UInt64) throws -> [Int] {
            var generator = SeededGenerator(state: seed)
            var machine = try RandomStop.Machine.makeMachine()
            return try (0..<20).map { _ in
                try machine.send(.drive, using: &generator)
                return machine.state.stop
            }
        }
        #expect(try run(seed: 42) == run(seed: 42))
        #expect(try run(seed: 42) != run(seed: 43))
    }

    @Test("a value the collection lists twice is picked twice as often")
    func repeatedValuesWeigh() throws {
        let start = try RepeatedPick.Machine.makeMachine()
        var generator = SeededGenerator(state: 1)
        var ones = 0
        let runs = 3_000
        for _ in 0..<runs {
            var machine = start
            try machine.send(.pick, using: &generator)
            if machine.state.value == 1 { ones += 1 }
        }
        // 2/3 of 3,000 is 2,000; the bounds are more than five standard deviations wide.
        #expect((1_870...2_130).contains(ones))
    }

    @Test("step stays the check's single step: several outcomes still throw")
    func stepStaysStrict() throws {
        var machine = try RandomStop.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.ambiguousAction) { try machine.step(.drive) }
        #expect(machine.snapshot == before)
    }

    @Test("an actor's process picks its own stop and keeps running")
    func actorProcessPicks() async throws {
        // `Mutex` needs macOS 15; the package supports macOS 14.
        #if canImport(os)
        let arrivals = OSAllocatedUnfairLock<[Int]>(initialState: [])
        #else
        let arrivals = Mutex<[Int]>([])
        #endif
        let van = try await RoamingVan.Machine.Actor(machine: RoamingVan.Machine.makeMachine(),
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
            reached.insert(try RandomHour.Machine.makeMachine(using: &generator).state.hour)
        }
        #expect(reached == Set(1...12))
        var first = SeededGenerator(state: 9), second = SeededGenerator(state: 9)
        #expect(try RandomHour.Machine.makeMachine(using: &first).state == RandomHour.Machine.makeMachine(using: &second).state)
        #expect(try RandomHour.Machine.makeMachine(.init(hour: 7)).state.hour == 7)
        let clock = try await RandomHour.Machine.Actor()
        #expect((1...12).contains(await clock.state.hour))
    }
}
