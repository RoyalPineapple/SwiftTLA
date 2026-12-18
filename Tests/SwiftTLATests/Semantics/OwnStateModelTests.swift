@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// A model with state and `@Action` methods of its own next to its members: its own part is one more box of its
/// system, the box `self`, wired, passed out and held like any member.
struct OwnStateModelTests {
    /// The graph of a check of `machine` that reaches no failure.
    private func graph<Machine: StateMachine>(_ machine: Machine) throws -> ReachabilityGraph<Machine>? {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return nil
        }
        return graph
    }

    private func edges<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>) -> Int {
        graph.transitions.values.reduce(0) { $0 + $1.count }
    }

    /// The states of `graph`, read from the formal projection under `names`, in order.
    private func states<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>, _ names: [String]) throws -> Set<String> {
        try Set(graph.transitions.keys.map { snapshot in
            let projection = try graph.formalProjection(of: snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            return names.map { fields[$0].map { "\($0)" } ?? "?" }.joined(separator: "/")
        })
    }

    @Test("The own part is one more box: the model takes the steps of the same model with the part as a member")
    func ownPartMatchesFlatModel() throws {
        // The hand count. A state is (level, sensor drained, siren ringing, low-battery message waiting, alarm waiting).
        // Before the warning (level 0) there are two states: the start, and the sensor drained with its message
        // waiting. The warning sends the alarm, from outside (`batteryWarning` is an input of the model) or by the
        // delivery of the sensor's message. After it, three things are free: the level (1, or 2 after `reset`), the
        // sensor (not drained; drained and its message taken; drained and its message waiting for ever, since the
        // level is no longer 0), and the alarm (waiting, or delivered and the siren ringing): 2 * 3 * 2 = 12 states.
        // 14 states in all.
        // Transitions: the start has `drain` and `batteryWarning`; the drained start has `batteryWarning` and the
        // delivery of the low battery: 4. Of the 12 later states, `reset` runs in the 6 at level 1, the delivery of
        // the alarm in the 6 where it waits, and `drain` in the 4 where the sensor is not drained: 16. 20 in all.
        guard let home = try graph(AlarmHome.Interleaving.makeMachine()),
              let flat = try graph(FlatAlarmHome.Interleaving.makeMachine()) else { return }
        #expect(home.transitions.count == 14)
        #expect(edges(home) == 20)
        #expect(flat.transitions.count == home.transitions.count)
        #expect(edges(flat) == edges(home))
        let homeStates = try states(home, ["selfLevel", "sensorDrained", "sirenRinging", "_queue_sensor_lowBattery",
            "_queue_self_alarm"])
        let flatStates = try states(flat, ["panelLevel", "sensorDrained", "sirenRinging", "_queue_sensor_lowBattery",
            "_queue_panel_alarm"])
        #expect(homeStates == flatStates)
    }

    @Test("Own actions are inputs, a wire to an own action waits once, and an own effect is wired like a member's")
    func ownActionsAndEffects() throws {
        var home = try AlarmHome.Interleaving.makeMachine()
        #expect(try home.isEnabled(.batteryWarning))
        #expect(try home.isEnabled(.drain))
        #expect(try !home.isEnabled(.reset))
        try home.send(.drain)
        #expect(home.snapshot.queues.map(\.count) == [1, 0])
        try home.send(.deliver_sensor_lowBattery)
        #expect(home.snapshot.queues.map(\.count) == [0, 1])
        #expect(try !home.isEnabled(.batteryWarning))
        let waiting = try home.describeForReport(home.snapshot)
        #expect(waiting.hasPrefix("self: ") && waiting.contains("sensor: ") && waiting.contains("siren: ")
            && waiting.contains("self.alarm waits: alarm()"), "\(waiting)")
        try home.send(.deliver_self_alarm)
        try home.send(.reset)

        // Run, the model takes the input and then every delivery: the alarm is wired inside, so nothing leaves.
        var run = try AlarmHome.Interleaving.makeMachine()
        #expect(try run.run(.drain).isEmpty)
        #expect(run.snapshot.queues.map(\.count) == [0, 0])
        #expect(try run.formalCall(for: .reset).name == "reset")
        #expect(try run.formalCall(for: .deliver_self_alarm).name == "deliver_self_alarm")
    }

    @Test("A claim reads the own state and the members' state of one struct")
    func claimsReadOwnStateAndMembers() throws {
        let start = try AlarmHome.Interleaving.makeMachine()
        let report = try start.checkReport(properties: [.ringsOnlyAfterWarning, .quietAgain], checkDeadlock: false,
            maximumStates: 1_000)
        guard case .exhausted = report.outcome, case .reached? = report.goals[.quietAgain] else {
            Issue.record("the claims over the own state and the siren did not hold as written:\n\(report)")
            return
        }
        let failing = try start.checkReport(properties: [.neverReset], checkDeadlock: false, maximumStates: 1_000)
        guard case .counterexample = failing.outcome else {
            Issue.record("the reset was never found:\n\(failing)")
            return
        }
        #expect(failing.description.contains("neverReset") && failing.description.contains("self: "), "\(failing)")
    }

    @Test("A model holding the model wires its own effect and passes its own action through")
    func ownPartOfAMember() throws {
        // Alone, the keeper's own effect leaves it, under its own name, in the step that made it.
        var keeper = try AlarmKeeper.Interleaving.makeMachine()
        #expect(try keeper.run(.drain).map(\.signature) == ["alarm()"])
        #expect(try keeper.run(.reset).isEmpty)

        // The hand count. The estate's inputs are `drain` and `reset`; `batteryWarning` is not passed through. So the
        // states are: the start, drained (message waiting in the keeper), warned with the alarm waiting, warned and
        // ringing, reset with the alarm waiting, reset and ringing: 6. Transitions: drain, the keeper's delivery, then
        // `reset` and the alarm's delivery in either order (2 + 1 + 1): 6.
        guard let estate = try graph(AlarmEstate.Interleaving.makeMachine()),
              let flat = try graph(FlatAlarmEstate.Interleaving.makeMachine()) else { return }
        #expect(estate.transitions.count == 6)
        #expect(edges(estate) == 6)
        #expect(flat.transitions.count == estate.transitions.count)
        #expect(edges(flat) == edges(estate))

        var run = try AlarmEstate.Interleaving.makeMachine()
        #expect(try run.run(.drain).isEmpty)
        #expect(run.snapshot.queues.map(\.count) == [0])
        #expect(try run.isEnabled(.reset))
        try run.send(.reset)
        let parts = try run.describeForReport(run.snapshot)
        #expect(parts.hasPrefix("keeper.self: ") && parts.contains("keeper.sensor: ") && parts.contains("siren: "),
            "\(parts)")
    }

    // MARK: - Own actions that read and call members

    @Test("An own action that calls a member's action and reads a member is one step of the whole model")
    func ownActionCallsMember() throws {
        // The hand count. A state is (left muted, right muted, quiet, right's level); the left speaker's level stays 0,
        // since its `turn` is no input. `quiet` becomes true only when `muteRight` runs after the left one is muted, so
        // (left, right, quiet) is one of five: neither muted, only the left, only the right, both with the right first
        // (not quiet), both with the left first (quiet). The level is 0, 1 or 2 in each, independently: 5 * 3 = 15.
        // Transitions: `mute` (the left's, passed through) in the 2 of the five where the left is not muted, 2 * 3 = 6;
        // `muteRight` in the 2 where the right is not muted (the right speaker's `require` refuses it otherwise),
        // 2 * 3 = 6; `turnRight` where the level is 0, once for each of the knob's two choices, 5 * 2 = 10. 22 in all.
        guard let stereo = try graph(Stereo.Interleaving.makeMachine()),
              let flat = try graph(FlatStereo.Machine.makeMachine()) else { return }
        #expect(stereo.transitions.count == 15)
        #expect(edges(stereo) == 22)
        #expect(flat.transitions.count == 15)
        #expect(edges(flat) == 22)
        let stereoStates = try states(stereo, ["selfQuiet", "leftIsMuted", "rightIsMuted", "rightLevel"])
        let flatStates = try states(flat, ["quiet", "leftIsMuted", "rightIsMuted", "rightLevel"])
        #expect(stereoStates == flatStates)

        // The own action changes the own state and the member at once, and reads the other member as it is.
        var run = try Stereo.Interleaving.makeMachine()
        try run.send(.mute)
        try run.send(.muteRight)
        let model = try run._systemModel()
        #expect(model.quiet && model.left.isMuted && model.right.isMuted)
        // The right speaker refuses a second `mute`, so the own action that calls it is not enabled.
        #expect(try !run.isEnabled(.muteRight))
        // The member's choice is the step's choice: two steps, one for each level.
        #expect(try run.successors().filter { $0.action == .turnRight }.count == 2)
        // The step is reported as the own action.
        #expect(try run.formalCall(for: .turnRight).name == "turnRight")

        let report = try Stereo.Interleaving.makeMachine().checkReport(properties: [.quietOnlyWhenBothMuted],
            checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the claim over the own state and both members did not hold:\n\(report)")
            return
        }
    }

    @Test("A member's request inside an own action is routed as the member's: a wired one waits, a passed one leaves")
    func memberRequestsInsideOwnAction() throws {
        var porch = try Porch.Interleaving.makeMachine()
        try porch.send(.ring)
        #expect(porch.snapshot.queues.map(\.count) == [1])
        let waiting = try porch.describeForReport(porch.snapshot)
        #expect(waiting.contains("speaker.beeped waits: beeped()"), "\(waiting)")
        // The wire holds one message: a second beep would overfill its queue. The model refuses the step, as it would
        // refuse the speaker's own `beep`.
        #expect(try !porch.isEnabled(.ring))
        try porch.send(.deliver_speaker_beeped)
        #expect(try porch.isEnabled(.ring))
        try porch.send(.ring)
        #expect(porch.snapshot.queues.map(\.count) == [1])

        // The speaker's `muted` passes through: it leaves the porch in the own action's step. `run` then delivers the
        // beep that still waits.
        #expect(try porch.run(.hush).map(\.signature) == ["muted()"])
        #expect(porch.snapshot.queues.map(\.count) == [0])
        let model = try porch._systemModel()
        #expect(model.rings == 2 && model.speaker.isMuted && model.log.notes == 2)
        // The speaker refuses a second `mute`, so `hush` is not enabled.
        #expect(try !porch.isEnabled(.hush))
        let report = try porch.describeForReport(porch.snapshot)
        #expect(report.hasPrefix("self: ") && report.contains("speaker: ") && report.contains("log: "), "\(report)")
    }

    // MARK: - Diagnostics

    private func expectDiagnostic(_ source: String, _ expected: String, sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Linked")
            Issue.record("the model compiled, expected: \(expected)", sourceLocation: sourceLocation)
        } catch {
            #expect(String(describing: error).contains(expected), "\(error)", sourceLocation: sourceLocation)
        }
    }

    private static let ownState = WiredSystemSourceFixture.stored + "\nprivate(set) var count = 0"

    @Test("A stored model that no wiring line names is no member: the own part cannot hold it")
    func memberWithoutWiring() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: Self.ownState + "\nprivate(set) var spare = Phone()",
            extra: "@Action mutating func reset() { count = 0 }"), "name it in the model's @Wiring")
    }

    @Test("An own action and a passthrough do not share a public name")
    func ownNameClash() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: Self.ownState,
            extra: "@Action mutating func tapPair() { count = 0 }"), "is an action or effect of 'Linked' itself")
    }

    @Test("Own stored state does not start from a member: only own methods and computed properties use one")
    func ownStateStartsFromMember() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: Self.ownState + "\nprivate(set) var seen = phone.waiting",
            extra: "@Action mutating func reset() { if phone.waiting { count = 0 } }"),
            "its stored state and its initializers start without the members")
    }

    @Test("A wire to an own action names an @Action method of the model")
    func wireToUnknownOwnAction() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: Self.ownState,
            wires: """
            Wire(\\.phone, .pairRequest, to: \\.device, .pairRequested)
            Wire(\\.device, .accepted, to: .reset)
            Passthrough(\\.phone, .tapPair)
            """,
            extra: "@Action mutating func clear() { count = 0 }"), "'reset' is not an @Action method of 'Linked'")
    }
}
