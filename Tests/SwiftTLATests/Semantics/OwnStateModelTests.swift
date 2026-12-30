@_spi(Checking) @testable import SwiftTLA
@testable import CheckFixtures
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
        // The hand count. An owned member's output is taken inside the step that makes it, and the siren's `rang` only
        // breaks, so nothing waits: the siren rings exactly when the level is 1 or more, and draining the sensor at
        // level 0 warns at once. A state is (level, sensor drained): (0, no), then (1 or 2, no or yes): 5 states.
        // Transitions: from the start `drain` and `batteryWarning`, each to level 1: 2. At level 1 `reset`, twice, and
        // `drain` where not drained, once: 3. At level 2 `drain` where not drained: 1. 6 in all.
        guard let home = try graph(_CheckedSubject<AlarmHome>(configuredWith: .init())),
              let flat = try graph(_CheckedSubject<FlatAlarmHome>(configuredWith: .init())) else { return }
        #expect(home.transitions.count == 5)
        #expect(edges(home) == 6)
        #expect(flat.transitions.count == home.transitions.count)
        #expect(edges(flat) == edges(home))
        let homeStates = try states(home, ["selfLevel", "sensorDrained", "sirenRinging"])
        let flatStates = try states(flat, ["panelLevel", "sensorDrained", "sirenRinging"])
        #expect(homeStates == flatStates)
    }

    @Test("Own actions are inputs, and an owned member's output is taken inside the step that makes it")
    func ownActionsAndEffects() throws {
        var home = try _CheckedSubject<AlarmHome>(configuredWith: .init())
        #expect(try home.isEnabled(.batteryWarning))
        #expect(try home.isEnabled(.drain))
        #expect(try !home.isEnabled(.reset))
        #expect(home.snapshot.queues.isEmpty)
        try home.step(.drain)
        #expect(try !home.isEnabled(.batteryWarning))
        let model = try home._systemModel()
        #expect(model.level == 1 && model.sensor.drained && model.siren.ringing)
        let parts = try home.describeForReport(home.snapshot)
        #expect(parts.hasPrefix("self: ") && parts.contains("sensor: ") && parts.contains("siren: "), "\(parts)")
        try home.step(.reset)

        // Run, the model takes the input: nothing leaves.
        var run = try _CheckedSubject<AlarmHome>(configuredWith: .init())
        #expect(try run.send(.drain).isEmpty)
        #expect(try run.formalCall(for: .reset).name == "reset")
    }

    @Test("A claim reads the own state and the members' state of one struct")
    func claimsReadOwnStateAndMembers() throws {
        let start = try _CheckedSubject<AlarmHome>(configuredWith: .init())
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

    @Test("A model holding the model takes its own output and calls its own actions, in one step")
    func ownPartOfAMember() throws {
        // Alone, the keeper's own effect leaves it, under its own name, in the step that made it.
        var keeper = try _CheckedSubject<AlarmKeeper>(configuredWith: .init())
        #expect(try keeper.send(.drain) == [.alarm])
        #expect(try keeper.send(.reset).isEmpty)

        // The hand count. The estate's inputs are `drain` and `reset`; `batteryWarning` is not forwarded, and the
        // keeper refuses `reset` before the warning. `drain` reaches the sensor two walls in; the sensor's low battery
        // warns the keeper, whose alarm rings the siren, all inside the step. So the states are the start, warned and
        // ringing, and reset and ringing: 3, and the transitions `drain` and then `reset`: 2. The flat estate, with
        // every model one wall in, takes the same steps.
        guard let estate = try graph(_CheckedSubject<AlarmEstate>(configuredWith: .init())),
              let flat = try graph(_CheckedSubject<FlatAlarmEstate>(configuredWith: .init())) else { return }
        #expect(estate.transitions.count == 3)
        #expect(edges(estate) == 2)
        #expect(flat.transitions.count == estate.transitions.count)
        #expect(edges(flat) == edges(estate))

        var run = try _CheckedSubject<AlarmEstate>(configuredWith: .init())
        #expect(try !run.isEnabled(.reset))
        #expect(try run.send(.drain).isEmpty)
        let model = try run._systemModel()
        #expect(model.keeper.level == 1 && model.keeper.sensor.drained && model.siren.ringing)
        #expect(try run.isEnabled(.reset))
        try run.step(.reset)
        let parts = try run.describeForReport(run.snapshot)
        #expect(parts.contains("keeper.self: ") && parts.contains("keeper.sensor: ") && parts.contains("siren: "),
            "\(parts)")
    }

    // MARK: - Own actions that read and call members

    @Test("An own action that calls a member's action and reads a member is one step of the whole model")
    func ownActionCallsMember() throws {
        // The hand count. A state is (left muted, right muted, quiet, right's level); the left speaker's level stays 0,
        // since its `turn` is no input. `quiet` becomes true only when `muteRight` runs after the left one is muted, so
        // (left, right, quiet) is one of five: neither muted, only the left, only the right, both with the right first
        // (not quiet), both with the left first (quiet). The level is 0, 1 or 2 in each, independently: 5 * 3 = 15.
        // Transitions: `mute` (the left's, forwarded) in the 2 of the five where the left is not muted, 2 * 3 = 6;
        // `muteRight` in the 2 where the right is not muted (the right speaker's `#when` refuses it otherwise),
        // 2 * 3 = 6; `turnRight` where the level is 0, once for each of the knob's two choices, 5 * 2 = 10. 22 in all.
        guard let stereo = try graph(_CheckedSubject<Stereo>(configuredWith: .init())),
              let flat = try graph(FlatStereo(configuredWith: .init())) else { return }
        #expect(stereo.transitions.count == 15)
        #expect(edges(stereo) == 22)
        #expect(flat.transitions.count == 15)
        #expect(edges(flat) == 22)
        let stereoStates = try states(stereo, ["selfQuiet", "leftIsMuted", "rightIsMuted", "rightLevel"])
        let flatStates = try states(flat, ["quiet", "leftIsMuted", "rightIsMuted", "rightLevel"])
        #expect(stereoStates == flatStates)

        // The own action changes the own state and the member at once, and reads the other member as it is.
        var run = try _CheckedSubject<Stereo>(configuredWith: .init())
        try run.step(.mute)
        try run.step(.muteRight)
        let model = try run._systemModel()
        #expect(model.quiet && model.left.isMuted && model.right.isMuted)
        // The right speaker refuses a second `mute`, so the own action that calls it is not enabled.
        #expect(try !run.isEnabled(.muteRight))
        // The member's choice is the step's choice: two steps, one for each level.
        #expect(try run.successors().filter { $0.action == .turnRight }.count == 2)
        // The step is reported as the own action.
        #expect(try run.formalCall(for: .turnRight).name == "turnRight")

        let report = try _CheckedSubject<Stereo>(configuredWith: .init()).checkReport(properties: [.quietOnlyWhenBothMuted],
            checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the claim over the own state and both members did not hold:\n\(report)")
            return
        }
    }

    @Test("A member's output inside an own action is taken in the same step, and the method may pass it out")
    func memberRequestsInsideOwnAction() throws {
        var porch = try _CheckedSubject<Porch>(configuredWith: .init())
        #expect(porch.snapshot.queues.isEmpty)
        // Each beep is logged in the step that rings.
        try porch.step(.ring)
        #expect(try porch._systemModel().log.notes == 1)
        try porch.step(.ring)
        #expect(try porch._systemModel().log.notes == 2)

        // The speaker's `muted` reaches the method, which passes it out as the porch's own `muted`, in the same step.
        let hush = try porch.steps().filter { $0.action == .hush }
        #expect(hush.map { $0.outputs.map { $0.swiftText() } } == [["muted"]])
        #expect(try porch.send(.hush) == [.muted])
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

    @Test("Own stored state does not start from a member: only own methods and computed properties use one")
    func ownStateStartsFromMember() {
        expectDiagnostic(WiredSystemSourceFixture.source(stored: Self.ownState + "\nprivate(set) var seen = phone.waiting",
            extra: "@Action mutating func reset() { if phone.waiting { count = 0 } }"),
            "its stored state and its initializers start without the members")
    }
}
