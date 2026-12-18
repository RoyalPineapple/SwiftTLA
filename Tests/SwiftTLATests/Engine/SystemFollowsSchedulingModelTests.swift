@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// `SystemMachine` takes the steps the engine model `SystemScheduling` decides, step for step. A check enables exactly
/// the deliveries the model enables, in every reachable state of real systems; a running system picks the step the
/// model's `pick` picks, and leaves the queues the model's lengths say, on the same script.
///
/// The model is the copy in SwiftTLAEngineModels, run as a machine; the system calls the generated copy in SwiftTLA.
/// The test tells the model what the real boxes answer: whether each receiver takes the message at the front of its
/// queue, and on which wire its step then sends.
struct SystemFollowsSchedulingModelTests {
    private typealias Model = SwiftTLAEngineModels.SystemScheduling

    /// The model's configuration for the system `Spec`: its boxes, its wires and what each wire does with a refusal.
    private static func configuration<Spec: SystemSpecification>(_: Spec.Type) -> Model.Configuration {
        let wires = Spec.wires
        return .init(boxes: Spec.members.count, senders: wires.map { $0.sender + 1 },
                     receivers: wires.map { $0.receiver + 1 }, processes: 0,
                     discarding: Set(wires.indices.filter { wires[$0].discards }.map { $0 + 1 }),
                     failing: Set(wires.indices.filter { wires[$0].fails }.map { $0 + 1 }),
                     capacity: SystemMachine<Spec>.capacity, oldestFirst: false)
    }

    /// What the receiver of each wire answers in `system`: whether it takes the message at the front, and the wire
    /// its step then sends on (zero: none).
    private static func answers<Spec: SystemSpecification>(_ system: SystemMachine<Spec>) throws
        -> [(accepted: Bool, reply: Int)] {
        let empty = Array(repeating: [TransitionEffectObservation](), count: Spec.wires.count)
        return try Spec.wires.indices.map { index in
            let wire = Spec.wires[index]
            let taken = try wire.receiverSteps(system.snapshot.members, front: system.snapshot.queues[index].first)
            try #require(taken.count <= 1, "a fixture's receiver takes a message in one way")
            let sent = Spec.route(taken.first?.requests ?? [], from: wire.receiver, onto: empty).queues.map(\.count)
            try #require(sent.reduce(0, +) <= 1, "a fixture's receiver sends at most one message")
            return (accepted: !taken.isEmpty, reply: (sent.firstIndex(of: 1) ?? -1) + 1)
        }
    }

    /// Sends the model the answers of the boxes of `system`.
    private static func tell<Spec: SystemSpecification>(_ model: inout Model.Machine, about system: SystemMachine<Spec>)
        throws {
        for (index, answer) in try answers(system).enumerated() {
            let wire = index + 1
            if answer.accepted != model.state.accepting.contains(wire) {
                try model.send(answer.accepted ? .accept(wire: wire) : .refuse(wire: wire))
            }
            if answer.reply != model.state.replies[index] {
                try model.send(.answer(wire: wire, sending: answer.reply))
            }
        }
    }

    // MARK: Checking

    /// In every reachable state of `Spec`'s checked graph, the deliveries the system enables are the model's.
    private func expectChecksTakeTheModelsSteps<Spec: SystemSpecification>(_: Spec.Type) throws {
        let report = try SystemMachine<Spec>.makeMachine()
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return
        }
        let configuration = Self.configuration(Spec.self)
        for snapshot in graph.transitions.keys {
            let system = SystemMachine<Spec>(members: snapshot.members, queues: snapshot.queues)
            var context = CheckingContext(registers: SystemMachine<Spec>.CheckingRegisters())
            let taken = try Spec.wires.indices.map { try system.delivery(on: $0, checking: &context) }
            let answers = try Self.answers(system)
            let enabled = Model.enabledSteps(length: snapshot.queues.map(\.count),
                                             accepting: Set(answers.indices.filter { answers[$0].accepted }.map { $0 + 1 }),
                                             replies: answers.map(\.reply), discarding: configuration.discarding,
                                             ready: [], processes: 0, capacity: configuration.capacity)
            let state = try system.describeForReport(snapshot)
            #expect(SystemMachine<Spec>.numbers(of: taken) == enabled, "\(state)")
        }
    }

    @Test("A check takes exactly the deliveries the model enables, in every reachable state")
    func checksTakeTheModelsSteps() throws {
        try expectChecksTakeTheModelsSteps(SplitAndEcho._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(Pairing._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(BellAndLamp._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(MeteredLog._SwiftTLASystem.self)
    }

    // MARK: Running

    /// Runs `script` on the system and on the model side by side: each outside input of the box at its index, then
    /// each inside step the system's scheduler picks, until the system is quiet. Returns the system's outputs and the
    /// picks, one list for each input.
    private func runSideBySide<Spec: SystemSpecification>(_: Spec.Type, _ script: [(box: Int, action: Spec.Action)])
        throws -> (outputs: [[TransitionEffectObservation]], picks: [[Int]]) {
        var system = try SystemMachine<Spec>.makeMachine()
        var model = try Model.Machine.makeMachine(configuration: Self.configuration(Spec.self))
        var order = Model.firstOrder(count: Spec.wires.count)
        var outputs: [[TransitionEffectObservation]] = [], picks: [[Int]] = []
        for input in script {
            let before = system.snapshot.queues.map(\.count)
            var context = CheckingContext(registers: SystemMachine<Spec>.CheckingRegisters())
            var made = try system.take(system.steps(checking: &context).filter { $0.action == input.action })
            let sentOn = before.indices.flatMap { wire in
                Array(repeating: wire + 1, count: system.snapshot.queues[wire].count - before[wire])
            }
            try #require(sentOn.count <= 2, "an input sends at most two messages")
            try model.send(.input(box: input.box + 1, first: sentOn.first ?? 0, second: sentOn.count > 1 ? sentOn[1] : 0))
            var picked: [Int] = []
            while true {
                try Self.tell(&model, about: system)
                let next = try system.runNext(order: &order, outputs: &made)
                guard next != 0 else {
                    #expect(try !model.isEnabled(.pick))
                    break
                }
                try model.send(.pick)
                #expect(model.state.ran == next)
                #expect(model.state.order == order)
                #expect(model.state.length == system.snapshot.queues.map(\.count))
                picked.append(next)
                try #require(picked.count < 100, "the system does not become quiet")
            }
            outputs.append(made)
            picks.append(picked)
        }
        return (outputs, picks)
    }

    @Test("A running system picks the model's step at every turn, round robin, until it is quiet")
    func runningSystemPicksTheModelsSteps() throws {
        let split = try runSideBySide(SplitAndEcho._SwiftTLASystem.self,
                                      [(0, .splitter(.split)), (0, .splitter(.split))])
        // Both echoes, then both answers, in the order of the wires: round robin from wire 1.
        #expect(split.picks == [[1, 2, 3, 4], [1, 2, 3, 4]])
        // The second answer of the first round sends `bothBack`, which no wire carries.
        #expect(split.outputs.map(\.count) == [1, 0])

        let pairing = try runSideBySide(Pairing._SwiftTLASystem.self,
                                        [(2, .server(.block)), (0, .phone(.tapPair)), (0, .phone(.tapPair))])
        // Request, check, denial, refusal: the phone is idle again and may ask again.
        #expect(pairing.picks == [[], [1, 2, 4, 6], [1, 2, 4, 6]])

        let bell = try runSideBySide(BellAndLamp._SwiftTLASystem.self, [(0, .bell(.press)), (0, .bell(.press))])
        // The lamp takes the first ring and refuses the second, which the wire drops.
        #expect(bell.picks == [[1], [1]])
    }

    @Test("run(_:) takes the input and then the picked steps until the system is quiet")
    func runEndsQuiet() throws {
        var system = try SplitAndEcho.Interleaving.makeMachine()
        let outputs = try system.run(.splitter(.split))
        #expect(outputs.count == 1)
        #expect(system.snapshot.queues.allSatisfy { $0.isEmpty })
        #expect(try !system.isEnabled(.deliver_splitter_left))
        #expect(try system.isEnabled(.splitter(.split)))
    }
}
