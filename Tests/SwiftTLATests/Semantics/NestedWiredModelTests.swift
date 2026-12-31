@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// A model with members is a member of another model, to any depth. An owned member's output crosses the walls of the
/// models that take it inside the step that made it; a linked member's waits at its door or on its wire.
struct NestedWiredModelTests {
    /// The states of `graph` as (presses, lit), read from the formal projection under the given field names, and the
    /// names of its transitions.
    private func shape<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>, presses: String, lit: String,
                                              call: (Machine.Action) throws -> String) throws
        -> (states: Set<[Int]>, transitions: [String]) {
        func values(_ snapshot: Machine.Identity) throws -> [Int] {
            let projection = try graph.formalProjection(of: snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            guard case .int(let pressed)? = fields[presses], case .int(let shining)? = fields[lit] else {
                Issue.record("missing fields in \(fields.keys.sorted())")
                return []
            }
            return [pressed, shining]
        }
        var states: Set<[Int]> = [], transitions: [String] = []
        for (source, edges) in graph.transitions {
            states.insert(try values(source))
            transitions += try edges.map { try call($0.action) }
        }
        return (states, transitions)
    }

    @Test("A press crosses three walls inside one step: the nested house takes the flat house's steps")
    func messageWaitsOnceAcrossWalls() throws {
        // The hand count. A state is (presses p, times lit l). The press leaves the remote, reaches the house's method
        // and lights the bulb inside the step of the tap, so l = p, and the button allows p <= 2: three states,
        // (0,0) (1,1) (2,2), and two taps. No model here has a wire, so none has an inside step.
        #expect(_CheckedSubject<House>._systemInsideStepCount == 0)
        #expect(_CheckedSubject<Remote>._systemInsideStepCount == 0)
        #expect(_CheckedSubject<Room>._systemInsideStepCount == 0)

        let nested = try _CheckedSubject<House>(configuredWith: .init())
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        let flat = try _CheckedSubject<FlatHouse>(configuredWith: .init())
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let nestedGraph) = nested.outcome, case .exhausted(let flatGraph) = flat.outcome else {
            Issue.record("exploration did not finish:\n\(nested)\n\(flat)")
            return
        }
        let start = try _CheckedSubject<House>(configuredWith: .init())
        let house = try shape(nestedGraph, presses: "remoteButtonPresses", lit: "roomBulbLit") {
            try start.formalCall(for: $0).name
        }
        let flatStart = try _CheckedSubject<FlatHouse>(configuredWith: .init())
        let flatHouse = try shape(flatGraph, presses: "buttonPresses", lit: "bulbLit") {
            try flatStart.formalCall(for: $0).name
        }
        #expect(house.states == [[0, 0], [1, 1], [2, 2]])
        #expect(house.transitions == ["tap", "tap"])
        #expect(flatHouse.states == house.states)
        #expect(flatHouse.transitions == house.transitions)
    }

    @Test("A running nested model takes the input in one step, and reports each part under its path")
    func runningNestedSystem() throws {
        var house = try _CheckedSubject<House>(configuredWith: .init())
        try house.step(.tap)
        #expect(house.snapshot.queues.isEmpty)
        #expect(try house._systemModel().room.bulb.lit == 1)
        let parts = try house.describeForReport(house.snapshot)
        #expect(parts.contains("remote.button: ") && parts.contains("room.bulb: "), "\(parts)")

        var run = try _CheckedSubject<House>(configuredWith: .init())
        #expect(try run.send(.tap).isEmpty)
        #expect(run.snapshot == house.snapshot)
        #expect(_CheckedSubject<House>.propertyDisplayNames[.room(.litAtMostTwice)] == "room.litAtMostTwice")
    }

    @Test("An inner delivery is a weakly fair inside step of the outer model, named under the inner model's role")
    func innerDeliveryIsAnInsideStep() throws {
        #expect(_CheckedSubject<TickBox>._systemInsideStepCount == 1)
        let start = try _CheckedSubject<TickBox>(configuredWith: .init())
        #expect(try start.formalCall(for: ._inside_counting(.deliver_self__send_counter)).name
            == "counting_deliver_self__send_counter")
        let fairness = try start.fairnessConditions()
        #expect(fairness.map(\.name) == ["counting.deliver_self__send_counter"])
        #expect(fairness.allSatisfy { !$0.isStrong })
        #expect(fairness.first?.matches(._inside_counting(.deliver_self__send_counter)) == true)

        // Holding the model adds no state and no step: the same graph as the inner model checked alone.
        let outer = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        let inner = try _CheckedSubject<TickCounting>(configuredWith: .init())
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let outerGraph) = outer.outcome, case .exhausted(let innerGraph) = inner.outcome else {
            Issue.record("exploration did not finish:\n\(outer)\n\(inner)")
            return
        }
        #expect(outerGraph.transitions.count == innerGraph.transitions.count)
        #expect(outerGraph.transitions.values.reduce(0) { $0 + $1.count }
            == innerGraph.transitions.values.reduce(0) { $0 + $1.count })
    }

    @Test("A claim of a model two walls in is checked on the top model and reported with its path")
    func innerClaimIsReportedWithItsPath() throws {
        let claim = _CheckedSubject<TickBox>.Property.counting(.counter(.belowTwo))
        #expect(_CheckedSubject<TickBox>.propertyDisplayNames[claim] == "counting.counter.belowTwo")
        #expect(_CheckedSubject<TickBox>.formalPropertyNames[claim] == "counting_counter_belowTwo")
        #expect(_CheckedSubject<TickBox>.invariantProperties.contains(claim))
        let report = try _CheckedSubject<TickBox>(configuredWith: .init())
            .checkReport(properties: [claim], checkDeadlock: false, maximumStates: 1_000)
        guard case .counterexample = report.outcome else {
            Issue.record("the counter reached two without a finding:\n\(report)")
            return
        }
        #expect(report.description.contains("counting.counter.belowTwo"), "\(report)")
    }

    @Test("A model with members declared in another file is a member, and its own output is taken by type")
    func wiredMemberInAnotherFile() throws {
        let system = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Home {
                @Owned private(set) var handset = Handset()
                @Linked var device = Device()

                @Action mutating func tapPair() throws {
                    try handset.tapPair()
                }

                @Outputs(of: \\Self.handset)
                private mutating func handsetSaid(_ output: Handset.Output) throws {
                    switch output {
                    case .request: try $device.send(.pairRequested)
                    }
                }

                @Outputs(of: \\Self.$device)
                private mutating func deviceSaid(_ output: Device.Output) throws {
                    switch output {
                    case .accepted: try handset.paired()
                    }
                }
            }
            """
        let client = """
            @_spi(Checking) import SwiftTLA

            @main struct Client {
                static func main() throws {
                    var home = try _CheckedSubject<Home>(configuredWith: .init())
                    _ = try home.send(.tapPair)
                    guard let start = try _CheckedSubject<Home>.initialMachines().first else { fatalError("no start") }
                    let report = try start.checkReport(properties: Set(_CheckedSubject<Home>.Property.allCases),
                        checkDeadlock: false, maximumStates: 1_000)
                    guard case .exhausted(let graph) = report.outcome else { fatalError("\\(report)") }
                    print("states: \\(graph.transitions.count)")
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Members.swift", Self.handsetMembers), ("System.swift", system),
            ("Client.swift", client)])
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("states: "), "\(result.output)")
    }

    // MARK: - A passed-through action with arguments

    /// The states and transitions of a checked machine whose only field is the recorder's `last`.
    private func countStatesAndTransitions<Machine: StateMachine>(_ machine: Machine) throws -> (states: Int, transitions: Int) {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return (0, 0)
        }
        return (graph.transitions.count, graph.transitions.values.reduce(0) { $0 + $1.count })
    }

    @Test("A forwarding action keeps its arguments: sent from outside, checked over its domain")
    func passthroughWithArguments() throws {
        // The hand count. The recorder's only field `last` starts at 0, and `record(value:)` sets it to a value of
        // 0...2 from any state: three states (last = 0, 1, 2), and from each three transitions, one for each value,
        // a self-loop included: nine. The box adds no state and no step.
        let alone = try countStatesAndTransitions(Recorder(configuredWith: .init()))
        let boxed = try countStatesAndTransitions(_CheckedSubject<RecorderBox>(configuredWith: .init()))
        #expect(alone.states == 3 && alone.transitions == 9)
        #expect(boxed.states == 3 && boxed.transitions == 9)

        var box = try _CheckedSubject<RecorderBox>(configuredWith: .init())
        #expect(try box.isEnabled(.record(value: 2)))
        #expect(try !box.isEnabled(.record(value: 3)))
        try box.step(.record(value: 2))
        #expect(try box._systemModel().recorder.last == 2)
        #expect(try box.formalCall(for: .record(value: 2)) == FormalActionCall(name: "record", arguments: [.int(2)]))
        #expect(try box.actionCandidates().count == 3)
        // A trace shows the public name and the arguments.
        #expect("\(_CheckedSubject<RecorderBox>.Action.record(value: 1))" == "record(value: 1)")
    }

    @Test("A forwarding action with arguments has the name it is written with")
    func renamedPassthroughWithArguments() throws {
        var box = try _CheckedSubject<RenamedRecorderBox>(configuredWith: .init())
        try box.step(.store(value: 1))
        #expect(try box._systemModel().recorder.last == 1)
        #expect(try box.formalCall(for: .store(value: 1)) == FormalActionCall(name: "store", arguments: [.int(1)]))
        #expect("\(_CheckedSubject<RenamedRecorderBox>.Action.store(value: 1))" == "store(value: 1)")
        let renamed = try countStatesAndTransitions(_CheckedSubject<RenamedRecorderBox>(configuredWith: .init()))
        #expect(renamed.states == 3 && renamed.transitions == 9)
    }

    @Test("A forwarding action with arguments crosses two walls with its arguments")
    func passthroughWithArgumentsTwoWallsOut() throws {
        // The same three states and nine transitions: neither wall adds a state or a step.
        let shelved = try countStatesAndTransitions(_CheckedSubject<RecorderShelf>(configuredWith: .init()))
        #expect(shelved.states == 3 && shelved.transitions == 9)

        var shelf = try _CheckedSubject<RecorderShelf>(configuredWith: .init())
        try shelf.step(.keep(value: 2))
        #expect(try shelf._systemModel().box.recorder.last == 2)
        #expect(try shelf.formalCall(for: .keep(value: 2)) == FormalActionCall(name: "keep", arguments: [.int(2)]))
        #expect("\(_CheckedSubject<RecorderShelf>.Action.keep(value: 0))" == "keep(value: 0)")
    }

    // MARK: - Every output of a member with members is taken

    /// The members of `Home` in a file of their own: a `Handset` with its phone, which passes the phone's request out
    /// as its own `request`, and forwards the phone's actions `tapPair` and `paired`.
    private static let handsetMembers = """
        @_spi(Checking) import SwiftTLA
        import SwiftTLAMacros

        \(WiredSystemSourceFixture.phone)

        /// Takes every request: a refused one would fail `NoUnacceptedMessage`.
        @TLAModel
        struct Device {
            @Outputs enum Output: Hashable, Sendable { case accepted }

            fileprivate(set) var checking = false
            @Action mutating func pairRequested() {
                if !checking {
                    checking = true
                    outputs.accepted()
                }
            }
        }

        @TLAModel
        struct Handset {
            @Outputs enum Output: Hashable, Sendable { case request }

            @Owned private(set) var phone = Phone()

            @Action mutating func tapPair() throws {
                try phone.tapPair()
            }

            @Action mutating func paired() throws {
                try phone.paired()
            }

            @Outputs(of: \\Self.phone)
            private mutating func phoneSaid(_ output: Phone.Output) {
                switch output {
                case .pairRequest: outputs.request()
                }
            }
        }
        """

    @Test("Checked by Swift: a model's method names every output of a member with members")
    func forgottenEffectOfWiredMember() throws {
        let system = """
            @_spi(Checking) import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Home {
                @Owned private(set) var handset = Handset()

                @Action mutating func tapPair() throws {
                    try handset.tapPair()
                }

                @Outputs(of: \\Self.handset)
                private mutating func handsetSaid(_ output: Handset.Output) {
                    switch output {
                    }
                }
            }
            """
        let forgotten = try runExternalGeneratedConsumer(files: [("Members.swift", Self.handsetMembers),
            ("System.swift", system), ("Client.swift", "@main struct Client { static func main() {} }")], run: false)
        #expect(forgotten.status != 0, "\(forgotten.output)")
        #expect(forgotten.output.contains("error: switch must be exhaustive"), "\(forgotten.output)")
        #expect(forgotten.output.contains("note: add missing case: '.request'"), "\(forgotten.output)")
    }
}
