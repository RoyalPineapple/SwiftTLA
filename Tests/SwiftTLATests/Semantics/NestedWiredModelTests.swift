@testable import SwiftTLA
import Testing

/// A wired model is a member of another model, to any depth. A message crosses the walls of the models that pass it
/// through in the step that made it, waits once on the one `Wire`, and crosses walls again in the step that delivers it.
struct NestedWiredModelTests {
    /// The states of `graph` as (presses, waiting, lit), read from the formal projection under the given field names,
    /// and its transitions as (action name, from, to).
    private func shape<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>, presses: String, lit: String,
                                              queue: String, call: (Machine.Action) throws -> String) throws
        -> (states: Set<[Int]>, transitions: [[Int]: [String: [[Int]]]]) {
        func values(_ snapshot: Machine.Snapshot) throws -> [Int] {
            let projection = try graph.formalProjection(of: snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            guard case .int(let pressed)? = fields[presses], case .int(let shining)? = fields[lit],
                  case .tuple(let waiting)? = fields[queue] else {
                Issue.record("missing fields in \(fields.keys.sorted())")
                return []
            }
            return [pressed, waiting.count, shining]
        }
        var states: Set<[Int]> = [], transitions: [[Int]: [String: [[Int]]]] = [:]
        for (source, edges) in graph.transitions {
            let from = try values(source)
            states.insert(from)
            for edge in edges {
                transitions[from, default: [:]][try call(edge.action), default: []].append(try values(edge.target))
            }
        }
        return (states, transitions)
    }

    @Test("A press crosses two walls and waits once: the nested house takes the flat house's steps")
    func messageWaitsOnceAcrossWalls() throws {
        // The hand count. A state is (presses p, messages waiting on the house's one wire q, times lit l). Every press
        // makes one message and every delivery lights the bulb once, so p = q + l, and the button allows p <= 2. The
        // wire holds one message (its capacity, 1), so q <= 1:
        //   p = 0: (0,0,0)                  p = 1: (1,1,0) (1,0,1)          p = 2: (2,1,1) (2,0,2)
        // five states. `tap` runs where p < 2 and no message waits, (0,0,0) and (1,0,1): a press while one waits would
        // overfill the queue, so the step is refused. The one delivery runs where q > 0, (1,1,0) and (2,1,1): four
        // transitions. The remote and the room have no wire and hold models of `@Action` steps, so they have no
        // inside step: the house has exactly one, its wire. The press reaches the house's queue in the `tap` step and
        // the bulb in the delivery step, so each message takes exactly ONE delivery step.
        #expect(House.Interleaving._systemInsideStepCount == 1)
        #expect(Remote.Interleaving._systemInsideStepCount == 0)
        #expect(Room.Interleaving._systemInsideStepCount == 0)

        let nested = try House.Interleaving.makeMachine()
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        let flat = try FlatHouse.Interleaving.makeMachine()
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let nestedGraph) = nested.outcome, case .exhausted(let flatGraph) = flat.outcome else {
            Issue.record("exploration did not finish:\n\(nested)\n\(flat)")
            return
        }
        let start = try House.Interleaving.makeMachine()
        let house = try shape(nestedGraph, presses: "remoteButtonPresses", lit: "roomBulbLit",
            queue: "_queue_remote_pressed") { try start.formalCall(for: $0).name }
        let flatStart = try FlatHouse.Interleaving.makeMachine()
        let flatHouse = try shape(flatGraph, presses: "buttonPresses", lit: "bulbLit",
            queue: "_queue_button_pressed") { try flatStart.formalCall(for: $0).name }

        let expected: Set<[Int]> = [[0, 0, 0], [1, 1, 0], [1, 0, 1], [2, 1, 1], [2, 0, 2]]
        #expect(house.states == expected)
        #expect(house.transitions.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } == 4)
        for (from, edges) in house.transitions {
            for (action, targets) in edges {
                for to in targets {
                    switch action {
                    case "tap": #expect(to == [from[0] + 1, from[1] + 1, from[2]])
                    case "deliver_remote_pressed": #expect(to == [from[0], from[1] - 1, from[2] + 1])
                    default: Issue.record("an unexpected step \(action) from \(from)")
                    }
                }
            }
        }
        // The flat house reaches the same states by the same steps; only the delivery's name says which wire it is.
        #expect(flatHouse.states == house.states)
        let renamed = flatHouse.transitions.mapValues { edges in
            Dictionary(uniqueKeysWithValues: edges.map { ($0.key == "deliver_button_pressed" ? "deliver_remote_pressed" : $0.key, $0.value) })
        }
        #expect(renamed == house.transitions)
    }

    @Test("A running nested system takes the input and the one delivery, and reports each part under its path")
    func runningNestedSystem() throws {
        var house = try House.Interleaving.makeMachine()
        try house.step(.tap)
        #expect(house.snapshot.queues.map(\.count) == [1])
        let waiting = try house.describeForReport(house.snapshot)
        #expect(waiting.contains("remote.button: ") && waiting.contains("room.bulb: ")
            && waiting.contains("remote.pressed waits: pressed()"), "\(waiting)")
        try house.step(.deliver_remote_pressed)
        #expect(house.snapshot.queues.map(\.count) == [0])

        var run = try House.Interleaving.makeMachine()
        #expect(try run.send(.tap).isEmpty)
        #expect(run.snapshot == house.snapshot)
        #expect(House.Interleaving.propertyDisplayNames[.room(.litAtMostTwice)] == "room.litAtMostTwice")
    }

    @Test("An inner delivery is a weakly fair inside step of the outer model, named under the inner model's role")
    func innerDeliveryIsAnInsideStep() throws {
        #expect(TickBox.Interleaving._systemInsideStepCount == 1)
        let start = try TickBox.Interleaving.makeMachine()
        #expect(try start.formalCall(for: ._inside_counting(.deliver_ticker_tick)).name == "counting_deliver_ticker_tick")
        let fairness = try start.fairnessConditions()
        #expect(fairness.map(\.name) == ["counting.deliver_ticker_tick"])
        #expect(fairness.allSatisfy { !$0.isStrong })
        #expect(fairness.first?.matches(._inside_counting(.deliver_ticker_tick)) == true)

        // Holding the model adds no state and no step: the same graph as the inner model checked alone.
        let outer = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        let inner = try TickCounting.Interleaving.makeMachine()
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
        let claim = TickBox.Interleaving.Property.counting(.counter(.belowTwo))
        #expect(TickBox.Interleaving.propertyDisplayNames[claim] == "counting.counter.belowTwo")
        #expect(TickBox.Interleaving.formalPropertyNames[claim] == "counting_counter_belowTwo")
        #expect(TickBox.Interleaving.invariantProperties.contains(claim))
        let report = try TickBox.Interleaving.makeMachine()
            .checkReport(properties: [claim], checkDeadlock: false, maximumStates: 1_000)
        guard case .counterexample = report.outcome else {
            Issue.record("the counter reached two without a finding:\n\(report)")
            return
        }
        #expect(report.description.contains("counting.counter.belowTwo"), "\(report)")
    }

    @Test("A wired model declared in another file is a member, and its passed-through effect is wired by type")
    func wiredMemberInAnotherFile() throws {
        let members = """
            import SwiftTLA
            import SwiftTLAMacros

            @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
            @Effects enum DeviceOut: Hashable, Sendable { case accepted }

            \(WiredSystemSourceFixture.phone)

            \(WiredSystemSourceFixture.device)

            @TLAModel
            struct Handset {
                private(set) var phone = Phone()

                @Wiring var wires: Wires<Self> {
                    Passthrough(\\.phone, .tapPair)
                    Passthrough(\\.phone, .pairRequest, as: "request")
                    Passthrough(\\.phone, .paired)
                }
            }
            """
        let system = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Home {
                private(set) var handset = Handset()
                private(set) var device = Device()

                @Wiring var wires: Wires<Self> {
                    Wire(\\.handset, .request, to: \\.device, .pairRequested)
                    Wire(\\.device, .accepted, to: \\.handset, .paired)
                    Passthrough(\\.handset, .tapPair)
                }
            }
            """
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    var home = try Home.Interleaving.makeMachine()
                    _ = try home.send(.tapPair)
                    guard let start = try Home.Machine.initialMachines().first else { fatalError("no start") }
                    let report = try start.checkReport(properties: Set(Home.Machine.Property.allCases),
                        checkDeadlock: false, maximumStates: 1_000)
                    guard case .exhausted(let graph) = report.outcome else { fatalError("\\(report)") }
                    print("states: \\(graph.transitions.count)")
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Members.swift", members), ("System.swift", system),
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

    @Test("A passed-through action keeps its arguments: sent from outside, checked over the member's own domain")
    func passthroughWithArguments() throws {
        // The hand count. The recorder's only field `last` starts at 0, and `record(value:)` sets it to a value of
        // 0...2 from any state: three states (last = 0, 1, 2), and from each three transitions, one for each value,
        // a self-loop included: nine. The box adds no state and no step: it has no wire.
        let alone = try countStatesAndTransitions(Recorder.Machine.makeMachine())
        let boxed = try countStatesAndTransitions(RecorderBox.Interleaving.makeMachine())
        #expect(alone.states == 3 && alone.transitions == 9)
        #expect(boxed.states == 3 && boxed.transitions == 9)

        var box = try RecorderBox.Interleaving.makeMachine()
        #expect(try box.isEnabled(.record(value: 2)))
        #expect(try !box.isEnabled(.record(value: 3)))
        try box.step(.record(value: 2))
        #expect(try box._systemModel().recorder.last == 2)
        #expect(try box.formalCall(for: .record(value: 2)) == FormalActionCall(name: "record", arguments: [.int(2)]))
        #expect(try box.actionCandidates().count == 3)
        // A trace shows the public name and the arguments.
        #expect("\(RecorderBox.Interleaving.Action.record(value: 1))" == "record(value: 1)")
    }

    @Test("A passed-through action with arguments takes the name as: gives it")
    func renamedPassthroughWithArguments() throws {
        var box = try RenamedRecorderBox.Interleaving.makeMachine()
        try box.step(.store(value: 1))
        #expect(try box._systemModel().recorder.last == 1)
        #expect(try box.formalCall(for: .store(value: 1)) == FormalActionCall(name: "store", arguments: [.int(1)]))
        #expect("\(RenamedRecorderBox.Interleaving.Action.store(value: 1))" == "store(value: 1)")
        let renamed = try countStatesAndTransitions(RenamedRecorderBox.Interleaving.makeMachine())
        #expect(renamed.states == 3 && renamed.transitions == 9)
    }

    @Test("A passed-through action with arguments crosses two walls with its arguments")
    func passthroughWithArgumentsTwoWallsOut() throws {
        // The same three states and nine transitions: neither wall adds a state or a step.
        let shelved = try countStatesAndTransitions(RecorderShelf.Interleaving.makeMachine())
        #expect(shelved.states == 3 && shelved.transitions == 9)

        var shelf = try RecorderShelf.Interleaving.makeMachine()
        try shelf.step(.keep(value: 2))
        #expect(try shelf._systemModel().box.recorder.last == 2)
        #expect(try shelf.formalCall(for: .keep(value: 2)) == FormalActionCall(name: "keep", arguments: [.int(2)]))
        #expect("\(RecorderShelf.Interleaving.Action.keep(value: 0))" == "keep(value: 0)")
        #expect(RecorderShelf.Interleaving.Action.keep(value: 0)
            == ._input_keep(._input_record(.record(value: 0))))
    }

    // MARK: - Every passed-through effect of a wired member is named

    /// The members of `Home` in a file of their own: a wired `Handset` that passes the phone's request out as
    /// `request`, and passes the phone's actions `tapPair` and `paired` through.
    private static let handsetMembers = """
        import SwiftTLA
        import SwiftTLAMacros

        @Effects enum PhoneOut: Hashable, Sendable { case pairRequest }
        @Effects enum DeviceOut: Hashable, Sendable { case accepted }

        \(WiredSystemSourceFixture.phone)

        \(WiredSystemSourceFixture.device)

        @TLAModel
        struct Handset {
            private(set) var phone = Phone()

            @Wiring var wires: Wires<Self> {
                Passthrough(\\.phone, .tapPair)
                Passthrough(\\.phone, .pairRequest, as: "request")
                Passthrough(\\.phone, .paired)
            }
        }
        """

    /// Compiles `Home`, holding the handset and the device, with `wires`.
    private func typeCheckHome(wires: String) throws -> (status: Int32, output: String) {
        let system = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Home {
                private(set) var handset = Handset()
                private(set) var device = Device()

                @Wiring var wires: Wires<Self> {
                    \(wires)
                }
            }
            """
        return try runExternalGeneratedConsumer(files: [("Members.swift", Self.handsetMembers), ("System.swift", system),
            ("Client.swift", "@main struct Client { static func main() {} }")], run: false)
    }

    @Test("Checked by Swift: a model names every effect that a wired member passes out, and need not name its actions")
    func forgottenEffectOfWiredMember() throws {
        let forgotten = try typeCheckHome(wires: """
            Wire(\\.device, .accepted, to: \\.handset, .paired)
            Passthrough(\\.handset, .tapPair)
            """)
        #expect(forgotten.status != 0, "\(forgotten.output)")
        #expect(forgotten.output.contains("error:") && forgotten.output.contains("_EveryEffect")
            && forgotten.output.contains("'request'"), "\(forgotten.output)")
        // Each of the three words names it. The handset's action `paired` is named by the wire into it, and its
        // action `tapPair` by a passthrough; neither is an effect the model must name.
        for word in ["Wire(\\.handset, .request, to: \\.device, .pairRequested)", "Passthrough(\\.handset, .request)",
                     "Ignored(\\.handset, .request)"] {
            let named = try typeCheckHome(wires: """
                \(word)
                Wire(\\.device, .accepted, to: \\.handset, .paired)
                Passthrough(\\.handset, .tapPair)
                """)
            #expect(named.status == 0, "\(word)\n\(named.output)")
        }
    }
}
