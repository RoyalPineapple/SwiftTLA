import SwiftTLACheckedModel
import SwiftTLAGateCore
import Foundation
import Testing
import SwiftTLAExport
@testable import UpstreamParity
@_spi(Checking) @testable import SwiftTLA

struct GuardedStepExecutionTests {
    /// One concrete binding and one scripted pick, including deliberately refused choices.
    private func attempt(_ action: GuardedProcesses.Action, pick: Int?, on held: inout GuardedProcesses) throws -> Bool {
        let turn = try #require(held._turnList.first { GuardedProcesses._ownedAction($0) == action })
        let script = ChoiceScript()
        script.start(pick.map { [$0] } ?? [])
        return ChoiceScript.$current.withValue(script) { held._take(turn) }
    }

    /// The two nine-step traces in Frames.tla, with the first return in either order.
    @Test(arguments: GuardedProcesses.Node.allCases)
    func heldReturnsKeepEachFamilyFrameSeparate(_ node: GuardedProcesses.Node) throws {
        typealias Worker = GuardedProcesses
        var native = try #require(try Worker.Machine.initialMachines().first {
            $0.state.entryReady == 1 && $0.state.bodyReady == 1
        })
        var held = try native._systemModelForStep()
        let sibling: Worker.Node = node == .first ? .second : .first
        let current = TLAValue.string(node.rawValue)
        let other = TLAValue.string(sibling.rawValue)
        let frame = TLAValue.record(["procedure": .string("choose"), "pc": .string("finish"), "parameter0": .int(0)])

        func check(_ pc: String, _ siblingPC: String, _ value: Int) throws {
            let actual = try _heldFormal(Worker.Machine.self, held)
            #expect(try actual == native.formalProjection(of: native.snapshot))
            let fields = Dictionary(uniqueKeysWithValues: actual.entries.map { ($0.token.description, $0.value) })
            let live = pc == "prepare" || pc == "body"
            let siblingLive = siblingPC == "prepare" || siblingPC == "body"
            let positions: TLAValue = .function([current: .string(pc), other: .string(siblingPC)])
            let stacks: TLAValue = .function([
                current: .tuple(live ? [frame] : []), other: .tuple(siblingLive ? [frame] : []),
            ])
            let arguments: TLAValue = .function([
                current: .int(live ? 1 : 0), other: .int(siblingLive ? 1 : 0),
            ])
            #expect(fields["pc"] == positions)
            #expect(fields["stack"] == stacks)
            #expect(fields["parameter0"] == arguments)
            #expect(held.value == value)
        }

        func take(_ action: Worker.Action, pick: Int? = nil, to pc: String, _ siblingPC: String, _ value: Int) throws {
            let moved = try attempt(action, pick: pick, on: &held)
            #expect(moved)
            native = try #require(try native.successors(for: action).first { $0.state.value == value })
            try check(pc, siblingPC, value)
        }

        try check("enter", "enter", 0)
        try take(.enter(process: node), pick: 1, to: "prepare", "enter", 1)
        try take(.enter(process: sibling), pick: 1, to: "prepare", "prepare", 1)
        try take(.procedure_choose_prepare(process: node), to: "prepare", "prepare", 3)
        try take(.procedure_choose_prepare(process: node), to: "body", "prepare", 3)
        let body = Worker.Action.procedure_choose_body(process: node)
        let rejected = try attempt(body, pick: 0, on: &held)
        #expect(!rejected)
        try check("body", "prepare", 3)
        try take(body, pick: 2, to: "finish", "prepare", 2)
        // Restoring both callers would give two well-formed but incorrect finish positions.
        held = try Worker.Machine._heldMachine(held)._systemModelForStep()
        try check("finish", "prepare", 2)
        try take(.procedure_choose_prepare(process: sibling), to: "finish", "body", 2)
        try take(.procedure_choose_body(process: sibling), pick: 1, to: "finish", "finish", 1)
        try take(.finish(process: node), to: "Done", "finish", 1)
        try take(.finish(process: sibling), to: "Done", "Done", 1)
    }

    // Frames.tla, independently cross-checked against frames.json. Only the two
    // positions and the shared value are needed to enumerate the control graph.
    // FramesRight determines both stacks and both argument cells at each vertex.
    static func frameReference(position: PositionProjection? = nil) throws -> CanonicalGraph {
        enum Phase: String {
            case enter, prepare, body, finish, done = "Done"
            var active: Bool { self == .prepare || self == .body }
        }
        let frame = TLAValue.record(TLARecord([
            .init("procedure", .string("choose")), .init("pc", .string("finish")), .init("parameter0", .int(0))
        ]))
        var initial: [CanonicalState] = []
        var states: [CanonicalState] = []
        var edges: [CanonicalEdge] = []
        for entry in 0...1 {
            for ready in 0...1 {
                func point(_ a: Phase, _ b: Phase, _ value: Int) throws -> CanonicalState {
                    func perNode(_ field: (Phase) -> TLAValue) -> TLAValue {
                        .function([.string("first"): field(a), .string("second"): field(b)])
                    }
                    var fields: [String: TLAValue] = [
                        "entryReady": .int(entry), "bodyReady": .int(ready), "value": .int(value),
                        "pc": perNode { .string($0.rawValue) },
                        "stack": perNode { .tuple($0.active ? [frame] : []) },
                        "parameter0": perNode { .int($0.active ? 1 : 0) }
                    ]
                    // Validate both frames before restoring the emitted control labels.
                    try position?.restore(in: &fields)
                    return try CanonicalState(bindings: fields.mapValues(CanonicalValue.init))
                }
                initial.append(try point(.enter, .enter, 0))
                var pending: [(Phase, Phase, Int)] = [(.enter, .enter, 0)]
                var seen = Set<CanonicalStateKey>()
                while let (first, second, value) = pending.popLast() {
                    let source = try point(first, second, value)
                    guard seen.insert(source.key).inserted else { continue }
                    states.append(source)
                    for left in [true, false] {
                        let site = left ? first : second
                        func emit(_ to: Phase, _ next: Int) throws {
                            let a = left ? to : first
                            let b = left ? second : to
                            let call = FormalActionCall(name: site.rawValue, arguments: [.string(left ? "first" : "second")])
                            edges.append(.init(source: source.key, action: call.description, target: try point(a, b, next).key))
                            pending.append((a, b, next))
                        }
                        switch site {
                        case .enter:
                            if entry == 1 { try emit(.prepare, 1) }
                        case .prepare:
                            if ready == 1 && value == 1 { try emit(.prepare, 3) }
                            else { try emit(.body, value) }
                        case .body:
                            if ready == 1 {
                                try emit(.finish, 1)
                                try emit(.finish, 2)
                            }
                        case .finish: try emit(.done, value)
                        case .done: break
                        }
                    }
                    if first == .done && second == .done {
                        edges.append(.init(source: source.key, action: "Terminating", target: source.key))
                    }
                }
            }
        }
        return try CanonicalGraph(initialStates: initial, states: states, edges: edges)
    }

    @Test("The held family matches every labelled edge and blocked choice of the native graph")
    func heldFamilyGraph() throws {
        typealias Worker = GuardedProcesses
        var queue = try Worker.Machine.initialMachines()
        #expect(queue.count == 4)
        var seen = Set<Worker.Machine.Snapshot>()
        let starts = try queue.map { try CanonicalState($0.formalProjection(of: $0.snapshot)) }
        var states: [CanonicalState] = []
        var edges: [CanonicalEdge] = []
        var terminals = 0
        while let native = queue.popLast() {
            guard seen.insert(native.snapshot).inserted else { continue }
            let start = try native._systemModelForStep()
            let source = try native.formalProjection(of: native.snapshot)
            #expect(try _heldFormal(Worker.Machine.self, start) == source)
            let state = try CanonicalState(source)
            states.append(state)
            var remaining = try native.successors()
            for node in Worker.Node.allCases {
                func check(_ action: Worker.Action, pick: Int? = nil) throws {
                    var copy = start
                    let moved = try attempt(action, pick: pick, on: &copy)
                    let identity = try _heldFormal(Worker.Machine.self, copy)
                    guard moved else {
                        #expect(identity == source)
                        return
                    }
                    let index = try #require(remaining.firstIndex {
                        $0.action == action && (pick == nil || $0.machine.state.value == pick)
                    })
                    let target = remaining.remove(at: index).machine
                    #expect(try identity == target.formalProjection(of: target.snapshot))
                    queue.append(target)
                    let label = try native.formalCall(for: action).description
                    edges.append(.init(source: state.key, action: label, target: try CanonicalState(identity).key))
                }
                try check(.enter(process: node), pick: 0)
                try check(.enter(process: node), pick: 1)
                try check(.procedure_choose_prepare(process: node))
                for pick in 0...2 { try check(.procedure_choose_body(process: node), pick: pick) }
                try check(.finish(process: node))
            }
            // The product totalizes a completed process family. Frames.tla
            // counts process turns only, so check that extra row separately.
            let done = TLAValue.function([.string("first"): .string("Done"), .string("second"): .string("Done")])
            if source.entries.contains(where: { $0.token.description == "pc" && $0.value == done }) {
                terminals += 1
                try #require(remaining.count == 1)
                let terminal = remaining.removeFirst()
                #expect(terminal.action == .Terminating)
                let label = try native.formalCall(for: terminal.action).description
                edges.append(.init(source: state.key, action: label, target: state.key))
                #expect(terminal.machine.snapshot == native.snapshot)
                #expect(try terminal.machine._systemStep().requests.isEmpty)
            }
            #expect(remaining.isEmpty)
        }
        #expect(terminals == 2)
        #expect(seen.count == 65)
        #expect(edges.count - terminals == 116)
        let actual = try CanonicalGraph(initialStates: starts, states: states, edges: edges)
        let expected = try Self.frameReference()
        #expect(actual.initialStateKeys == expected.initialStateKeys)
        #expect(actual.states == expected.states)
        #expect(actual.edges == expected.edges)

        // Mutate only the binding on a legal body edge. Every concrete state,
        // unlabelled edge, action name and edge count remains unchanged.
        let first = FormalActionCall(name: "body", arguments: [.string("first")]).description
        let second = FormalActionCall(name: "body", arguments: [.string("second")]).description
        let returning = try #require(edges.first { $0.action == first })
        var mutant = actual.edges
        mutant.remove(returning)
        mutant.insert(.init(source: returning.source, action: second, target: returning.target))
        #expect(mutant.count == actual.edgeCount)
        #expect(Set(mutant.map(\.action)) == actual.observedActions)
        #expect(mutant != expected.edges)
    }

    @Test("The first matching arm wins, unreached predicates stay lazy, and the guard above the arms rejects the step")
    func prioritizedBranches() throws {
        for var machine in try PrioritizedStep.Machine.initialMachines() {
            let before = machine.snapshot
            if machine.state.input == 3 {
                #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "input != 3 does not hold")) { try machine.step(.select) }
                #expect(machine.snapshot == before)
            } else {
                try machine.step(.select)
                #expect(machine.state.value == (machine.state.input == 0 ? 10 : 20))
            }
        }
    }

    @Test("Process and procedure guards suppress failing bodies and discard only blocked choice updates",
        arguments: [0, 1], [0, 1])
    func guardsProcessAndProcedure(entryReady: Int, bodyReady: Int) throws {
        let initial = try #require(try GuardedProcesses.Machine.initialMachines().first {
            $0.state.entryReady == entryReady && $0.state.bodyReady == bodyReady
        })
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 100)
        #expect(graph.deadlockedStates.isEmpty == (entryReady == 1 && bodyReady == 1))
        #expect(graph.transitions.keys.filter { $0.state.value == 0 }.count == 1)
        for node in GuardedProcesses.Node.allCases {
            var machine = initial
            let enter = GuardedProcesses.Action.enter(process: node)
            #expect(try machine.isEnabled(enter) == (entryReady == 1))
            if entryReady == 0 {
                #expect(try machine.successors(for: enter).isEmpty)
                #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "entryReady == 1 does not hold")) { try machine.step(enter) }
                #expect(machine.snapshot == initial.snapshot)
                continue
            }
            try machine.step(enter)
            #expect(machine.state.value == 1)
            let projection = try machine.formalProjection(of: machine.snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            let current = TLAValue.string(node.rawValue)
            let idle = TLAValue.string(node == .first ? "second" : "first")
            let frame = TLAValue.record(["procedure": .string("choose"), "pc": .string("finish"), "parameter0": .int(0)])
            #expect(fields["pc"] == .function([current: .string("prepare"), idle: .string("enter")]))
            #expect(fields["stack"] == .function([current: .tuple([frame]), idle: .tuple([])]))
            #expect(fields["parameter0"] == .function([current: .int(1), idle: .int(0)]))
            let prepare = GuardedProcesses.Action.procedure_choose_prepare(process: node)
            let body = GuardedProcesses.Action.procedure_choose_body(process: node)
            for other in GuardedProcesses.Node.allCases where other != node {
                #expect(try !machine.isEnabled(.procedure_choose_prepare(process: other)))
            }
            #expect(try machine.violatedInvariants(atLevel: 2).isEmpty)
            try machine.step(prepare)
            #expect(machine.state.value == (bodyReady == 1 ? 3 : 1))
            if bodyReady == 1 {
                #expect(try machine.isEnabled(prepare))
                #expect(try !machine.isEnabled(body))
                #expect(try machine.violatedInvariants(atLevel: 3).isEmpty)
                try machine.step(prepare)
                #expect(machine.state.value == 3)
            }
            #expect(try !machine.isEnabled(prepare))
            let before = machine.snapshot
            let successors = try machine.successors(for: body)
            #expect(try machine.isEnabled(body) == (bodyReady == 1))
            #expect(Set(successors.map { $0.state.value }) == (bodyReady == 1 ? [1, 2] : []))
            #expect(throws: bodyReady == 1 ? GeneratedMachineError.ambiguousAction : .noMatchingSuccessor(reason: "divisor > 0 && bodyReady == 1 does not hold")) {
                try machine._step(body)
            }
            #expect(machine.snapshot == before)
            #expect(Set(graph.transitions[before, default: []].filter { $0.action == body }.map(\.target))
                == Set(successors.map(\.snapshot)))
            for successor in successors {
                #expect(try successor.isEnabled(.finish(process: node)))
                for other in GuardedProcesses.Node.allCases where other != node {
                    #expect(try successor.isEnabled(.enter(process: other)))
                    #expect(try !successor.isEnabled(.finish(process: other)))
                }
            }
        }
#if compiler(>=6.2)
        if entryReady == 1 && bodyReady == 1 {
            let source = testSourceFile("GuardedStepExecutionFixtures.swift")
            let authored = try Data(contentsOf: source)
            let text = String(decoding: authored, as: UTF8.self)
            let rendered = try CheckedGraphSpecification(result: Gate.check(source: text, file: source.path),
                declaration: "GuardedProcesses", nativeStart: { try initial.formalProjection(of: initial.snapshot) })
            let module = rendered.tlaBundle.root
            let cfg = try #require(module.cfg)
            try checkBooleanProcedureGuard(in: text)
            let workers = rendered.actions.filter { $0.sourceName == "procedure.choose.prepare" }
            try #require(workers.count == 2)
            let nativeCalls = try Set(GuardedProcesses.Node.allCases.map {
                try initial.formalCall(for: .procedure_choose_prepare(process: $0)).description
            })
            #expect(Set(workers.map(\.emittedInvocationName)) == nativeCalls)
            #expect(Set(workers.map(\.renderedName)) == nativeCalls)
            Attachment.record(Array(authored), named: source.lastPathComponent)
            Attachment.record(Array(module.tla.utf8), named: "\(module.name).tla")
            Attachment.record(Array(cfg.utf8), named: "\(module.name).cfg")
        }
#endif
    }

    private func checkBooleanProcedureGuard(in source: String) throws {
        let booleanSource = source
            .replacingOccurrences(of: "var bodyReady: Int = #anyOf(0...1)", with: "var bodyReady = true")
            .replacingOccurrences(of: "_ divisor: Int", with: "_ divisor: Bool")
            .replacingOccurrences(of: "choose(1)", with: "choose(true)")
            .replacingOccurrences(of: "bodyReady == 1", with: "bodyReady")
            .replacingOccurrences(of: "divisor > 0", with: "divisor")
            .replacingOccurrences(of: "1 / divisor", with: "1")
        let turn = try CheckedTurn(source: booleanSource, declaration: "GuardedProcesses")
        let fields = turn.checked.fields
        #expect(fields.first { $0.name.swift == "bodyReady" }?.type == .bool)
        let plan = try #require(turn.checked.processes.first?.plan)
        let frames = plan.turns.compactMap(\.frame)
        #expect(frames.map(\.procedure) == ["choose", "choose"])
        #expect(frames.map { $0.arguments.map(\.kind) } == [[.bool(true)], [.bool(true)]])
    }

    @Test("Whole-step guards precede body evaluation and preserve every enabled branch", arguments: [0, 1])
    func guardsAlgorithmExecution(ready: Int) throws {
        var machine = try GuardedAlgorithm.Machine.makeMachine(.init(ready: ready, value: 0))
        let initial = machine.snapshot
        let successors = try machine.successors(for: .choose)
        #expect(try machine.isEnabled(.choose) == (ready == 1))
        #expect(Set(successors.map { $0.state.value }) == (ready == 1 ? [1, 2] : []))
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        var visited: [GuardedAlgorithm.Machine.Snapshot] = []
        #expect(try machine.visitSuccessors(for: .choose, checking: &context) {
            visited.append($0.snapshot)
            return true
        } == (ready == 1))
        #expect(visited == successors.map(\.snapshot))
        #expect(throws: ready == 1 ? GeneratedMachineError.ambiguousAction : .noMatchingSuccessor(reason: "ready == 1 does not hold")) {
            try machine._step(.choose)
        }
        #expect(machine.snapshot == initial)

        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 5)
        #expect(Set(graph.transitions[initial, default: []].map(\.target)) == Set(successors.map(\.snapshot)))
        #expect(graph.transitions.count == (ready == 1 ? 5 : 1))
        #expect(graph.deadlockedStates == (ready == 1 ? [] : [initial]))
        for var successor in successors {
            #expect(try !successor.isEnabled(.choose))
            #expect(try successor.isEnabled(.finish))
            let state = successor.state
            try successor.step(.finish)
            #expect(successor.state == state)
            #expect(try successor.isEnabled(.Terminating))
        }
    }

    @Test("A step guard that can overflow commits when it holds and keeps the exported evaluation check")
    func guardOverflowKeepsEvaluationCheck() throws {
        var successful = try CheckedGuardOverflow.Machine.makeMachine(.init(count: 1))
        let transitionBefore = successful.state
        try successful.step(.advance)
        #expect(transitionBefore.count == 1 && successful.state.count == 0)

        let rendered = try CheckedTurn(machine: CheckedGuardOverflow.Machine.self, in: "GuardedStepExecutionFixtures.swift")
        // TypeOK is always selected beside the evaluation check.
        #expect(Set(rendered.exported.checks.invariants.map(\.text)) == ["advance_defined", "TypeOK"])
        #expect(rendered.bundle.cfg.contains("INVARIANT advance_defined"))
        #expect(rendered.bundle.cfg.contains("INVARIANT TypeOK"))
    }
}

// An overflow in the author's guard stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension GuardedStepExecutionTests {
    @Test("A step guard that overflows stops the process")
    func guardOverflowStops() async {
        await #expect(processExitsWith: .failure) {
            let machine = try? CheckedGuardOverflow.Machine.makeMachine(.init(count: Int.max))
            _ = try? machine?.successors(for: .advance)
        }
    }
}
#endif
