import Testing
@testable import SwiftTLA

@Suite("Duplicate occurrences of one action")
struct DuplicateSuccessorDeduplicationTests {
    private typealias Model = DuplicateUnionSuccessorModel
    private typealias Slot = Model.Slot

    @Test("Every arm retains its physical slot and endpoint, while application dispatch offers distinct results")
    func preservesEveryArmInOrder() throws {
        let start = try Model(configuredWith: .init())
        let first: Slot = .first(Model.Mark(label: "a", weight: 1))
        let second: Slot = .first(Model.Mark(label: "b", weight: 2))
        let empty: Slot = .second(.none)
        let marks: FormalDictionary<Int, Slot> = [1: first, 2: second]
        var reached: [Model] = []
        var scripts: [RecordedChoice] = []
        try start.visitOutcomes(for: .pick, resuming: nil) { outcome in
            guard case .step(let step) = outcome else { return true }
            #expect(step.action == .pick)
            #expect(step.branch != nil)
            reached.append(step.successor)
            scripts.append(try #require(step.recordedBinding().choice))
            return true
        }
        try #require(reached.count == 5)
        #expect(scripts.map(\.taken) == [[0], [1], [2], [3], [4]])
        #expect(scripts.allSatisfy { $0.sizes == [5] })
        #expect(reached.map { $0.slot.tlaValue } == [first, second, first, empty, second].map(\.tlaValue))
        #expect(reached[0].marks.tlaValue == marks.tlaValue)
        #expect(reached[0].snapshot == reached[2].snapshot)
        #expect(reached[1].snapshot == reached[4].snapshot)
        #expect(reached[1].marks.isEmpty && reached[3].marks.isEmpty)
        #expect(reached[3].snapshot == start.snapshot)
        let distinct = try start.successors(for: .pick)
        #expect(distinct.map(\.snapshot) == [reached[0].snapshot, reached[1].snapshot, start.snapshot])

        let run = try CheckerRun.validate(initialMachines: [start], maximumStates: 5,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
        let graph = try #require(run.graph)
        // Only the root row has the empty initial marks. Later rows can preserve a nonempty dictionary.
        #expect(Array(graph.topology.offsets.prefix(2)) == [0, 5])
        #expect(Array(graph.topology.targets.prefix(5)) == [2, 3, 2, 1, 3])
        #expect(graph.topology.initial == [1])
        #expect(run.summary.states == 5)
        #expect(run.summary.edges == 25)
        #expect(graph.topology.offsets == [0, 5, 10, 15, 20, 25])

        let receipts = scripts.enumerated().map { index, script in
            ChoiceReceipt(slot: index + 1, visit: index + 1, ordinal: index + 1, script: script)
        }
        func confirm(slot: Int, receipt: ChoiceReceipt) throws -> Bool {
            var replay = try ConcreteReplay(start)
            return try replay.confirm(from: start.snapshot, action: .pick, target: reached[slot - 1].snapshot,
                                      ordinal: slot, choice: receipt, at: (slot, slot))
        }
        for slot in 1...5 {
            #expect(try confirm(slot: slot, receipt: receipts[slot - 1]))
        }
        for (one, other) in [(1, 3), (2, 5)] {
            #expect(try !confirm(slot: one, receipt: receipts[other - 1]))
            #expect(try !confirm(slot: other, receipt: receipts[one - 1]))
        }
    }

    @Test("A visit's physical identity includes site, output order, addressed reply and copy")
    func referenceIdentity() throws {
        // ObserverIdentity.tla, using the native production key directly. The visit's
        // script and arm are evidence and do not enter the key.
        let start = try Model(configuredWith: .init())
        typealias Move = MachineStep<Model>
        typealias Key = MachineStepKey<Model>
        func effect(_ n: Int, copy: Int? = nil) -> TransitionEffectObservation {
            var value = TransitionEffectObservation(n, named: "event", fields: [.init("value", n)])
            value.copyNumber = copy
            return value
        }
        let batch = [effect(1), effect(2)]
        func move(_ turn: Int?, copy: Int = 1, pair: [TransitionEffectObservation]? = nil,
                  reply: Int = 3, source: Int? = nil) -> Move {
            .init(action: .pick, successor: start, inside: turn, outputs: pair ?? batch,
                  reply: effect(reply, copy: copy), branch: .init(arm: source))
        }
        let moves = [move(1), move(2), move(1, source: 3), move(1, pair: Array(batch.reversed())),
                     move(1, reply: 4), move(1, copy: 2)]
        for limit in 0...moves.count {
            var first: [Key: Int] = [:]
            let representatives = moves.prefix(limit).enumerated().map { index, step in
                let key = Key(step)
                if first[key] == nil { first[key] = index + 1 }
                return first[key]
            }
            #expect(representatives == Array([1, 2, 1, 4, 5, 6].prefix(limit)).map { Optional($0) })
        }
        #expect(Key(move(nil)) != Key(move(1)))
    }

    @Test("A consumer stop leaves a physical prefix even when its last arm repeats the first")
    func stopsOnThirdArm() throws {
        let start = try Model(configuredWith: .init())
        var choices: [[Int]] = []
        try start.visitOutcomes(for: .pick, resuming: nil) { outcome in
            guard case .step(let step) = outcome else { return true }
            choices.append(try #require(step.recordedBinding().choice).taken)
            return choices.count < 3
        }
        #expect(choices == [[0], [1], [2]])
    }
}
