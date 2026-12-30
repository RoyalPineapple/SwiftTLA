@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// `SystemSnapshot` takes the steps the engine model `SystemScheduling` decides, step for step. A check enables exactly
/// the inside steps the model enables, in every reachable state of real systems; a running system picks the step the
/// model's `pick` picks, and leaves the queues the model's lengths say, on the same script.
///
/// The model is the copy in SwiftTLAEngineModels, run as a machine; the system calls the generated copy in SwiftTLA.
/// The test tells the model what the real boxes answer: whether each receiver takes the message at the front of its
/// queue, whether each member's inside step (a process turn, or a delivery inside a wired member) can run, and on
/// which wire each inside step then sends.
struct SystemFollowsSchedulingModelTests {
    private typealias Model = SwiftTLAEngineModels.SystemScheduling

    /// The model's configuration for the system `Spec`: its boxes, its wires and how many messages each wire's queue
    /// holds. A refused message waits, and `NoUnacceptedMessage` fails.
    private static func configuration<Spec: SystemSpecification>(_: Spec.Type) -> Model.Configuration {
        let wires = Spec.wires
        // A handler runs on the owner. Its wire address follows all the
        // declared members, and the reference numbers boxes from one.
        let parent = Spec.members.count
        let boxes = parent + 1
        let receivers = wires.map { ($0.carried == nil ? parent : $0.linkedMember) + 1 }
        return .init(boxes: boxes, senders: wires.map { $0.sender + 1 }, receivers: receivers,
                     processes: SystemSnapshot<Spec>._systemInsideStepCount - wires.count,
                     capacities: SystemSnapshot<Spec>.capacities, oldestFirst: false)
    }

    /// The box that takes the system's inside step `number`, and its steps, before the system admits the messages they
    /// send: the receiver's steps for the message at the front of a wire, or a member's own inside steps.
    private static func insideSteps<Spec: SystemSpecification>(
        _ system: SystemSnapshot<Spec>, _ number: Int, outbox target: Int?, empty: [any WireMailbox]
    ) throws -> [SystemBoxStep] {
        if number <= Spec.wires.count {
            let wire = Spec.wires[number - 1]
            var models = system.snapshot.models
            guard models.queues[number - 1].count > 0 else { return [] }
            // Ask the receiver with an empty publication queue, so the model
            // independently decides whether the real queue has room. Preserve
            // the front input, all other queues and the receiver's own state.
            if let target, models.queues[target].count > 0 {
                models.queues[target] = empty[target]
                let owner = try Spec.updatedOwner(system.snapshot.owner, models.members, models.configuration, queues: models.queues)
                models = SystemSnapshot<Spec>(configuration: models.configuration,
                                             owner: owner, leases: models.leases).snapshot.models
            }
            var results: [SystemBoxStep] = []
            let site = _OwnedTurn(number: number, box: -1, turn: number)
            let demand = try ReceiverDemand(publishing: target.map { Spec.wires[$0] }, bounds: Spec._sends(site))
            try wire.visitReceiver(models, demand: demand) { event in
                if case .step(let step, _, _, _) = event { results.append(step) }
            }
            return results
        }
        var rest = number - Spec.wires.count
        for (box, member) in Spec.members.enumerated() {
            if rest <= member.insideStepCount {
                var steps: [SystemBoxStep] = []
                // Supply the raw operation. The independent model below applies the real queue bounds.
                try member.inside(system.snapshot.members[box], box, rest, nil, nil, nil, nil, { true }) { _, event in
                    if case .step(let step, _, _, _) = event { steps.append(step) }
                }
                return steps
            }
            rest -= member.insideStepCount
        }
        return []
    }

    /// What the boxes answer in `system` for each inside step: for a wire, whether its receiver takes the message at
    /// the front; for a member's inside step, whether the member can take it; and the wire the step then sends on
    /// (zero: none).
    private static func answers<Spec: SystemSpecification>(_ system: SystemSnapshot<Spec>) throws
        -> [(taken: Bool, reply: Int)] {
        let cleared = try SystemSnapshot<Spec>.installingDrivers(in: system.snapshot.members, from: nil)
        let empty = Spec.queues(cleared)
        let routes = system.shape(for: cleared).routes
        return try (1..<SystemSnapshot<Spec>._systemInsideStepCount + 1).map { number in
            let target: Int?
            if number <= Spec.wires.count, Spec.wires[number - 1].carried != nil {
                let wire = Spec.wires[number - 1]
                target = Spec.wires.firstIndex {
                    $0.linkedMember == wire.linkedMember && $0.carried == nil && $0.copyNumber == wire.copyNumber
                }
            } else {
                target = nil
            }
            let taken = try insideSteps(system, number, outbox: target, empty: empty)
            try #require(taken.count <= 1, "a fixture's inside step runs in one way")
            var leases = system.snapshot.leases
            var members = cleared
            _ = try Spec.route(taken.first?.requests ?? [], into: &members, routes: routes, leases: &leases, includePosts: false)
            var sent = Spec.queues(members).map(\.count)
            if let step = taken.first, let target {
                let outbox = try #require(step.driver?.queues.outbox)
                sent[target] += outbox.count
            }
            try #require(sent.reduce(0, +) <= 1, "a fixture's inside step sends at most one message")
            return (taken: !taken.isEmpty, reply: (sent.firstIndex(of: 1) ?? -1) + 1)
        }
    }

    /// Sends the model the answers of the boxes of `system`.
    private static func tell<Spec: SystemSpecification>(_ model: inout Model, about system: SystemSnapshot<Spec>)
        throws {
        for (index, answer) in try answers(system).enumerated() {
            let step = index + 1
            if step <= Spec.wires.count, answer.taken != model.accepting.contains(step) {
                try model.step(answer.taken ? .accept(wire: step) : .refuse(wire: step))
            }
            if step > Spec.wires.count, answer.taken != model.ready.contains(step) {
                try model.step(answer.taken ? .enable(step: step) : .disable(step: step))
            }
            if answer.reply != model.replies[index] {
                try model.step(.answer(step: step, sending: answer.reply))
            }
        }
    }

    // MARK: Checking

    /// In every reachable state of `Spec`'s checked graph, the inside steps the system enables are the model's.
    private func expectChecksTakeTheModelsSteps<Spec: SystemSpecification>(_: Spec.Type) throws where Spec.Configuration == EmptyModelConfiguration {
        let report = try SystemSnapshot<Spec>(configuredWith: .init())
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return
        }
        let configuration = Self.configuration(Spec.self)
        for system in graph.transitions.keys {
            let count = SystemSnapshot<Spec>._systemInsideStepCount
            let taken = try (1..<count + 1).map { try system.insideStep($0) }
            for index in taken.indices {
                #expect(taken[index].allSatisfy { $0.inside == index + 1 })
            }
            let answers = try Self.answers(system)
            let wires = Spec.wires.count
            let accepting = Set(answers.indices.filter { $0 < wires && answers[$0].taken }.map { $0 + 1 })
            let ready = Set(answers.indices.filter { $0 >= wires && answers[$0].taken }.map { $0 + 1 })
            let enabled = Model.enabledSteps(length: system.queues.map(\.pending.count), accepting: accepting,
                                             replies: answers.map(\.reply), ready: ready,
                                             processes: configuration.processes, capacities: configuration.capacities)
            let state = try system.describeForReport(system)
            #expect(taken.indices.filter { !taken[$0].isEmpty }.map { $0 + 1 } == enabled, "\(state)")
            // A receiver refuses the message at the front exactly when the model calls it unaccepted.
            let lengths = system.queues.map(\.pending.count)
            let models = system.models
            #expect(try system.refusesAFront(from: models, on: system.shape(for: models.members)) == (1..<wires + 1).contains {
                Model.isUnaccepted(queued: lengths[$0 - 1], accepted: accepting.contains($0))
            }, "\(state)")
            // Idle exactly when the model says so: no message waits, no inside step is enabled, every member is idle.
            let membersIdle = try Spec.members.indices.allSatisfy {
                try Spec.members[$0].idle(system.members[$0], $0, .observation)
            }
            #expect(try system.isIdle == Model.isIdle(length: system.queues.map(\.pending.count), enabled: enabled,
                                                      membersIdle: membersIdle), "\(state)")
        }
    }

    @Test("A check takes exactly the inside steps the model enables, in every reachable state")
    func checksTakeTheModelsSteps() throws {
        try expectChecksTakeTheModelsSteps(SplitAndEcho._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(Pairing._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(StuckBell._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(MeteredLog._SwiftTLASystem.self)
        // An inner delivery that sends on an outer wire, and a member's process turns.
        try expectChecksTakeTheModelsSteps(EchoLamp._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(Office._SwiftTLASystem.self)
        try expectChecksTakeTheModelsSteps(NestedOffice._SwiftTLASystem.self)
    }

    // MARK: Running

    /// Runs `script` on the system and on the model side by side: each outside input of the owner, then
    /// each inside step the system's scheduler picks, until the system is quiet. Returns the system's outputs and the
    /// picks, one list for each input.
    private func runSideBySide<Spec: SystemSpecification>(_: Spec.Type, _ script: [Spec.Action])
        throws -> (outputs: [[TransitionEffectObservation]], picks: [[Int]]) where Spec.Configuration == EmptyModelConfiguration {
        var system = try SystemSnapshot<Spec>(configuredWith: .init())
        var model = try Model(configuredWith: Self.configuration(Spec.self))
        // One run across the script, so that the scheduler's order carries from input to input as the model's does.
        // An application's `send` starts each run from the first order.
        var order = _TurnOrder()
        let run = MachineRun<SystemSnapshot<Spec>>()
        var outputs: [[TransitionEffectObservation]] = [], picks: [[Int]] = []
        for input in script {
            let before = system.snapshot.queues.map(\.pending.count)
            try order.execution.begin(inDomain: true)
            let taken = try run.input(input, to: system)
            try order.execution.commitInput()
            // The reference keeps one continuous order across the script.
            // Supply that order explicitly instead of starting a fresh round robin.
            let prior = order.execution.scheduler.order
            if !prior.isEmpty { try order.execution.prepare(count: prior.count, previous: prior) }
            system = taken.machine
            var made = taken.requests
            let sentOn = before.indices.flatMap { wire in
                Array(repeating: wire + 1, count: system.snapshot.queues[wire].pending.count - before[wire])
            }
            try #require(sentOn.count <= 2, "an input sends at most two messages")
            try model.step(.input(box: Spec.members.count + 1, first: sentOn.first ?? 0, second: sentOn.count > 1 ? sentOn[1] : 0))
            var picked: [Int] = []
            while true {
                try Self.tell(&model, about: system)
                guard let next = try run.take(system, schedule: &order) else {
                    #expect(try !model.isEnabled(.pick))
                    break
                }
                system = next.taken.machine
                made += next.taken.requests
                try model.step(.pick)
                #expect(model.ran == next.number)
                #expect(model.order == order.execution.scheduler.order)
                #expect(model.length == system.snapshot.queues.map(\.pending.count))
                picked.append(next.number)
                try #require(picked.count < 100, "the system does not become quiet")
            }
            try order.execution.finish()
            outputs.append(made)
            picks.append(picked)
        }
        return (outputs, picks)
    }

    @Test("A running system picks the model's step at every turn, round robin, until it is quiet")
    func runningSystemPicksTheModelsSteps() throws {
        let split = try runSideBySide(SplitAndEcho._SwiftTLASystem.self,
                                      [.split, .split])
        // The split sends through both echoes' doors (wires 3 and 4) inside the input's step. Round robin from wire 1:
        // the left echo hears (3), then the right (4), then the left answer (1), then the right (2).
        #expect(split.picks == [[3, 4, 1, 2], [3, 4, 1, 2]])
        // The second answer of the first round makes the splitter's `bothBack`, which the model passes out.
        #expect(split.outputs.map(\.count) == [1, 0])

        let pairing = try runSideBySide(Pairing._SwiftTLASystem.self,
                                        [.block, .tapPair, .tapPair])
        // Every member is owned: the request, the check, the denial and the refusal are all inside the tap's step.
        #expect(pairing.picks == [[], [], []])

        let bell = try runSideBySide(StuckBell._SwiftTLASystem.self, [.press, .press])
        // The lamp takes the first ring and refuses the second, which waits: no step is picked after the second press.
        #expect(bell.picks == [[1], []])

        // The tap waits at the pair's door, wire 2. Its delivery presses the button two walls in, and the echo's answer
        // leaves the pair inside that step, onto wire 1, under the same capacity rule as an input; then wire 1 delivers.
        let echo = try runSideBySide(EchoLamp._SwiftTLASystem.self, [.tap, .tap])
        #expect(echo.picks == [[2, 1], [2, 1]])

        // The job is the worker's inside the post's step; then the worker's two process turns run, inside steps 1 and
        // 2. The second job is held and nothing more runs: the process has finished.
        let office = try runSideBySide(Office._SwiftTLASystem.self, [.post, .post])
        #expect(office.picks == [[1, 2], []])
    }

    @Test("send(_:) takes the input and then the picked steps until the system is quiet")
    func sendEndsQuiet() throws {
        var system = try _CheckedSubject<SplitAndEcho>(configuredWith: .init())
        let outputs = try system.send(.split)
        #expect(outputs == [.bothBack])
        #expect(system.snapshot.queues.allSatisfy { $0.pending.isEmpty })
        #expect(try !system.isEnabled(.deliver_self__send_left))
        #expect(try system.isEnabled(.split))
    }
}
