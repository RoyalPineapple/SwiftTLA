@testable import CheckFixtures
@testable import SwiftTLA
import Testing

/// The one live runtime: `send` runs an input and then the inside steps until the model is idle, and `connect`
/// delivers each output right after the step that made it, with the state of that step.
struct LiveMachineTests {
    @Test("Send on a model with members returns the outputs that leave it, in the order its steps made them")
    func wiredSendReturnsTopOutputsInOrder() throws {
        var machine = try _CheckedSubject<LiveDoorbell>(configuredWith: .init())
        // The press clicks (the input step), then the chime takes the ring at its door and rings (an inside step),
        // and the doorbell passes its answer out (another).
        #expect(try machine.send(.press) == [.clicked, .rang(count: 1)])
        #expect(try machine.send(.press) == [.clicked, .rang(count: 2)])
        #expect(try machine._systemModel().$chime.member.rings == 2)
    }

    @MainActor
    @Test("Connect delivers each output after its step, with the state of that step")
    func connectDeliversPerStep() throws {
        var received: [(output: _CheckedSubject<LiveDoorbell>.Output, rings: Int)] = []
        let session = try _CheckedSubject<LiveDoorbell>(configuredWith: .init()).connect { output, state in
            received.append((output: output, rings: state.$chime.member.rings))
        }
        try session.send(.press)
        // The click leaves before the chime rings; the ring leaves after it.
        #expect(received.map(\.output) == [.clicked, .rang(count: 1)])
        #expect(received.map(\.rings) == [0, 1])
    }

    @MainActor
    @Test("A model without members has the same send and the same handler shape")
    func singleModelHasTheSameShape() throws {
        var machine = try Kettle(configuredWith: .init())
        #expect(try machine.send(.switchOn) == [.started, .boiled])
        #expect(machine.boiling)

        var received: [(output: Kettle.Output, boiling: Bool)] = []
        let session = try Kettle(configuredWith: .init()).connect { output, state in
            received.append((output: output, boiling: state.boiling))
        }
        try session.send(.switchOn)
        // `started` leaves with the input step, before the process boils; `boiled` leaves with the turn.
        #expect(received.map(\.output) == [.started, .boiled])
        #expect(received.map(\.boiling) == [false, true])
    }

    @Test("The one runtime keeps a process's place on the author's struct between sends")
    func processKeepsItsPlaceBetweenSends() async throws {
        // The model runs on its own struct, which says where its process stands.
        let _: any _LinkedModel.Type = TwoGates.self
        var machine = try TwoGates(configuredWith: .init())
        // The first opening lets the process past its first step, and it stops at the second.
        #expect(try machine.send(.open) == [.first])
        #expect(machine.passed == 1)
        // Losing the place would pass the first step again.
        #expect(try machine.send(.open) == [.second])
        #expect(machine.passed == 2)

        let received = Locked<[TwoGates.Output]>([])
        let actor = try await MachineActor<TwoGates> { output, _, _ in
            received.withLock { $0.append(output) }
        }
        try await actor.send(.open)
        try await actor.send(.open)
        #expect(received.withLock { $0 } == [.first, .second])
        #expect(await actor.state.passed == 2)
    }

    @Test("A turn that waits with .pending, changing nothing, is no step: the run settles instead of running on")
    func waitingTurnIsNoStep() async throws {
        let _: any _LinkedModel.Type = Doorman.self
        var machine = try Doorman(configuredWith: .init())
        try machine.send(.knock)
        #expect(machine.knocks == 1 && !machine.entered)
        try machine.send(.openDoor)
        #expect(machine.entered)

        let actor = try await MachineActor<Doorman>()
        try await actor.send(.knock)
        try await actor.send(.openDoor)
        #expect(await actor.state.entered)
    }

    @Test("A press waits while the door's inbox is full and leaves the state unchanged")
    func fullWireRefuses() throws {
        var machine = try _CheckedSubject<LiveDoorbell>(configuredWith: .init())
        try machine.send(.mute)
        // The muted chime refuses both rings. Each press needs room for its one ring, so two fit.
        #expect(try machine.send(.press) == [.clicked])
        #expect(try machine.send(.press) == [.clicked])
        let before = machine.snapshot
        let input = try #require(machine.wires.firstIndex { $0.delivery == .deliver_self__send_chime })
        #expect(before.queues[input].pending.count == 2)
        #expect(before.queues[input].capacity == 2)
        // A linked delivery is independent of input admission. Ask for the
        // delivery itself to see why the ring still occupies the door.
        #expect(try !machine.isEnabled(.deliver_self__send_chime))
        let refusals = RefusalReasons()
        try machine.visitLive(.deliver_self__send_chime, inputOnly: false, resuming: .init(picking: nil, refusals: refusals)) { _ in
            Issue.record("A muted chime accepted the ring")
            return false
        }
        #expect(refusals.reason == "!muted does not hold")
        #expect(machine.snapshot == before)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "A wire this step can send on is full")) {
            try machine.send(.press)
        }
        #expect(machine.snapshot == before)
    }

    @Test("A model whose inside steps never stop throws after the bound the scheduling model sets")
    func neverIdleThrows() throws {
        var machine = try Spinner(configuredWith: .init())
        let start = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "spin is a step inside the model, not an input")) { try machine.send(.spin) }
        #expect(machine.snapshot == start)

        let bound = SystemScheduling.maximumInsideSteps()
        var schedule = _TurnOrder()
        // The same run used by a live machine, with no external input at startup.
        #expect(throws: MachineRunError.stillRunning(steps: bound)) {
            try MachineRun<Spinner>.run(&machine, input: nil, schedule: &schedule) { _, _ in }
        }
        #expect(schedule.execution.committed == bound)
        #expect(machine.turn == bound % 3)
    }
}
