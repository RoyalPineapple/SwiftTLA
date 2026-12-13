import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

private typealias Value = SwiftTLA.ModelValue
private typealias RootedMachine = RootedVisit<Value>.Machine

private struct RootedEdge: Hashable {
    let source: [Value]
    let action: RootedMachine.Action
    let target: [Value]
}

/// The scenario's export over `count` model values, with every invariant selected.
private func keyedVisitExport(keys count: Int) throws -> TLAModuleBundle {
    let scenario = KeyedVisit<Value>.Machine.ValidationScenario.run(
        "keys\(count)", configuration: .init(keys: Set(Value.first(count))),
        checking: Set(KeyedVisit<Value>.Machine.Property.allCases))
    return try CompiledModel(contentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        .render(validation: scenario).tlaBundle
}

private func rootedVisitExport(keys count: Int) throws -> TLAModuleBundle {
    let keys = Value.first(count)
    let scenario = RootedVisit<Value>.Machine.ValidationScenario.run(
        "rooted\(count)", configuration: .init(keys: Set(keys), first: keys[0]),
        checking: Set(RootedVisit<Value>.Machine.Property.allCases))
    return try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "RootedVisit")
        .render(validation: scenario).tlaBundle
}

/// A model generic over an equality-only key type cannot tell two keys apart unless its configuration
/// does. The export derives the classes of interchangeable keys from the configuration and gives TLC a
/// `SYMMETRY` over them for each safety-only scenario. Explicit `Symmetry(...)` stays opt-in.
@Suite("Symmetry derived from a model's key type parameter")
struct DerivedKeySymmetryTests {
    @Test("keys the configuration does not tell apart form one class: TLC permutes all of them")
    func oneClassPermutesEveryKey() throws {
        let bundle = try keyedVisitExport(keys: 3)
        #expect(bundle.cfg.contains("SYMMETRY KeySymmetry"), "\(bundle.cfg)")
        #expect(bundle.tla.contains("KeySymmetry == "), "\(bundle.tla)")
        #expect(bundle.tla.contains("KeySymmetry == Permutations(Key)"), "\(bundle.tla)")
        #expect(!bundle.tla.contains("KeySymmetryClasses"), "\(bundle.tla)")
        // `Permutations` comes from TLC through the module's EXTENDS: the root module instances no module.
        #expect(bundle.tla.split(separator: "\n").contains { $0.hasPrefix("EXTENDS ") && $0.contains("TLC") }, "\(bundle.tla)")
        #expect(!bundle.tla.contains("INSTANCE"), "\(bundle.tla)")
        #expect(try declaredKeySymmetryClasses(bundle) == [["k1", "k2", "k3"]])
    }

    @Test("a key the configuration names is in no class: TLC permutes only the others")
    func distinguishedKeyIsFixed() throws {
        let bundle = try rootedVisitExport(keys: 4)
        #expect(bundle.cfg.contains("CONSTANT KeySymmetryClasses = {{k2, k3, k4}}"), "\(bundle.cfg)")
        #expect(bundle.cfg.contains("SYMMETRY KeySymmetry"), "\(bundle.cfg)")
        #expect(bundle.tla.contains("CONSTANT KeySymmetryClasses"), "\(bundle.tla)")
        #expect(!bundle.tla.contains("Permutations(Key)"), "\(bundle.tla)")
        #expect(try declaredKeySymmetryClasses(bundle) == [["k2", "k3", "k4"]])
    }

    @Test("each fixed root has its own complete graph and every concrete witness replays", arguments: 1...3)
    func rootedInputsHaveExactGraphs(count: Int) throws {
        let keys = Value.first(count)
        let model = try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "RootedVisit")
        for first in keys {
            let remaining = keys.filter { $0 != first }
            let run = RootedMachine.ValidationScenario.run("rooted-\(count)-\(first)",
                configuration: .init(keys: Set(keys), first: first),
                checking: [.seenIsConfigured], deadlock: .violated)
            let starts = try run.initialMachines()
            try #require(starts.count == 1)
            let initial = try #require(starts.first)
            let graph = try run.explore(maximumStates: 16)
            try checkRootedGraph(graph, initial: initial, first: first, remaining: remaining)

            // Of at most two non-root keys, only a pair gives TLC a nontrivial permutation.
            let classes = try declaredKeySymmetryClasses(model.render(validation: run).tlaBundle)
            #expect(classes == (remaining.count == 2 ? [remaining.map(\.description)] : nil), "root \(first)")
        }
    }

    @Test("two roots over the same key domain cannot share an exploration")
    func differentRootsCannotShareARun() throws {
        let keys = Value.first(3)
        let first = try RootedMachine.makeMachine(configuration: .init(keys: Set(keys), first: keys[0]))
        let second = try RootedMachine.makeMachine(configuration: .init(keys: Set(keys), first: keys[1]))
        #expect(first.snapshot == second.snapshot)
        #expect(throws: ExplorationError.configurationMismatch) {
            try ReachabilityGraph(initialMachines: [first, second], maximumStates: 16)
        }
    }

    private func checkRootedGraph(_ graph: ReachabilityGraph<RootedMachine>, initial: RootedMachine,
                                  first: Value, remaining: [Value]) throws {
        let oneMore = remaining.map { [first, $0] }
        let twoMore = remaining.flatMap { second in
            remaining.filter { $0 != second }.map { [first, second, $0] }
        }
        let histories = Set([[], [first]] + oneMore + twoMore)
        let expectedEdges = Set(histories.compactMap { history in
            history.last.map { RootedEdge(source: Array(history.dropLast()), action: .insert(key: $0), target: history) }
        })
        let terminals = Set(histories.filter { $0.count == remaining.count + 1 })

        let transitions = graph.transitions
        #expect(graph.initialStates == [initial.snapshot])
        #expect(initial.state.last.isEmpty && initial.state.seen.isEmpty)
        #expect(Set(transitions.keys.map(\.state.last)) == histories, "root \(first)")
        #expect(transitions.count == histories.count)
        let edges = transitions.flatMap { source, successors in
            successors.map { RootedEdge(source: source.state.last, action: $0.action, target: $0.target.state.last) }
        }
        #expect(Set(edges) == expectedEdges, "root \(first)")
        #expect(edges.count == expectedEdges.count)
        #expect(Set(graph.deadlockedStates.map(\.state.last)) == terminals)
        #expect(Set(graph.safetyViolations.keys.map(\.state.last)) == terminals)
        #expect(graph.safetyViolations.values.allSatisfy { $0 == [.deadlock] })

        for snapshot in transitions.keys {
            #expect(snapshot.state.seen == Set(snapshot.state.last))
            let trace = try graph.trace(to: snapshot)
            #expect(trace.count == snapshot.state.last.count + 1)
            #expect(trace.first?.state == initial.snapshot)
            #expect(trace.first?.action == nil)
            var replay = initial
            for step in trace.dropFirst() {
                let action = try #require(step.action)
                try replay.send(action)
                #expect(replay.snapshot == step.state)
            }
            #expect(replay.snapshot == snapshot)
            #expect(replay.configuration.first == first)
        }
    }

    @Test("a configuration that tells every key apart gets no symmetry")
    func everyKeyDistinguished() throws {
        // A sequence of seeds orders its keys, and a chain of successors names each key differently.
        let (k1, k2, k3) = (Value.first(3)[0], Value.first(3)[1], Value.first(3)[2])
        let scenario = KeyedClosure<Value>.Machine.ValidationScenario.run(
            "chain", configuration: .init(successors: [k1: [k2], k2: [k3], k3: []], seeds: [k1]),
            checking: Set(KeyedClosure<Value>.Machine.Property.allCases))
        let bundle = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GenericModelRunTimeFixtures.swift"), declarationNamed: "KeyedClosure")
            .render(validation: scenario).tlaBundle
        #expect(!bundle.cfg.contains("SYMMETRY"), "\(bundle.cfg)")
        #expect(!bundle.tla.contains("KeySymmetry"), "\(bundle.tla)")
    }

    @Test("keys with equal entries in a configured dictionary are interchangeable")
    func dictionaryEntriesAreCompared() throws {
        let (k1, k2) = (Value.first(2)[0], Value.first(2)[1])
        let scenario = KeyedClosure<Value>.Machine.ValidationScenario.run(
            "isolated", configuration: .init(successors: [k1: [], k2: []], seeds: []),
            checking: Set(KeyedClosure<Value>.Machine.Property.allCases))
        let bundle = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GenericModelRunTimeFixtures.swift"), declarationNamed: "KeyedClosure")
            .render(validation: scenario).tlaBundle
        #expect(try declaredKeySymmetryClasses(bundle) == [["k1", "k2"]], "\(bundle.cfg)")
    }

    @Test("a scenario that selects a temporal property gets no symmetry")
    func temporalScenarioIsUnreduced() throws {
        let model = try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "SettlingKeyedVisit")
        let configuration = SettlingKeyedVisit<Value>.Configuration(keys: Set(Value.first(3)))
        let temporal = SettlingKeyedVisit<Value>.Machine.ValidationScenario.run(
            "temporal", configuration: configuration,
            checking: Set(SettlingKeyedVisit<Value>.Machine.Property.allCases))
        let rendered = try model.render(validation: temporal).tlaBundle
        #expect(!rendered.cfg.contains("SYMMETRY"), "\(rendered.cfg)")
        let safety = SettlingKeyedVisit<Value>.Machine.ValidationScenario.run(
            "safety", configuration: configuration, checking: [.seenIsConfigured])
        #expect(try model.render(validation: safety).tlaBundle.cfg.contains("SYMMETRY KeySymmetry"))
    }

    @Test("keys that export as strings or integers get no symmetry: TLC permutes only model values")
    func nonModelValueKeysAreUnreduced() throws {
        let model = try CompiledModel(contentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let names = KeyedVisit<String>.Machine.ValidationScenario.run(
            "names", configuration: .init(keys: ["Root", "Leaf"]),
            checking: Set(KeyedVisit<String>.Machine.Property.allCases))
        #expect(!(try model.render(validation: names).tlaBundle.cfg.contains("SYMMETRY")))
        let numbers = KeyedVisit<Int>.Machine.ValidationScenario.run(
            "numbers", configuration: .init(keys: [7, 9]),
            checking: Set(KeyedVisit<Int>.Machine.Property.allCases))
        #expect(!(try model.render(validation: numbers).tlaBundle.cfg.contains("SYMMETRY")))
    }

    @Test("the product sets no class-size limit: eight interchangeable keys form one class")
    func noClassSizeLimit() throws {
        #expect(try declaredKeySymmetryClasses(keyedVisitExport(keys: 8)) == [Value.first(8).map(\.description)])
    }

    @Test("a procedure cannot take a Key parameter: its default would be a key literal")
    func procedureKeyParameterIsRejected() throws {
        // A procedure parameter starts at `Value.defaultValue`, `k0` over model values: a key the
        // configuration does not hold, which every derived permutation would have to leave in place. The
        // compiler rejects the model, so no export holds such a literal. If this is ever accepted, add a
        // symmetry test with this model: `k0` must be in no class.
        let source = """
            enum KeyedHandoff<Key: TLAKey> {
                struct Configuration: Sendable {
                    let keys: Set<Key>
                }

                struct State {
                    var handled: Set<Key> = []
                }

                enum Step: String, CaseIterable { case enter, handle }
                enum Routine: String, CaseIterable { case handle }

                enum Action: Hashable, Sendable {
                    case enter(process: Key)
                    case procedure_handle_handle(process: Key)
                    case Terminating
                }

                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self, configuration: Configuration.self,
                          named: "KeyedHandoff") { state, config in
                        Algorithm("KeyedHandoff") {
                            let handled = state.handled
                            Procedure(Routine.handle, parameters: Key.self) { key in
                                Do(Step.handle) {
                                    Assign(handled, to: handled.inserting(key))
                                    Return()
                                }
                            }
                            Each(config.keys) { member in
                                Do(Step.enter) { Call(Routine.handle, with: member) }
                            }
                        }
                        Invariant("handledIsConfigured") { state.handled.isSubset(of: config.keys) }
                    }
                }
            }
            """
        do {
            _ = try TLASpecVerifier.parseAndVerify(try modelDeclaration(source))
            Issue.record("a procedure with a Key parameter compiled; add a derived-symmetry test for it")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedTypeParameterOperation, "\(diagnostic)")
        }
    }

    @Test("every derived permutation commutes with the generated machine's steps", arguments: [2, 3, 4])
    func derivedGroupCommutesWithKeyedVisit(count: Int) throws {
        let classes = try #require(try declaredKeySymmetryClasses(keyedVisitExport(keys: count)))
        let found = try firstNonCommutingRenaming(
            KeyedVisit<Value>.Machine.initialMachines(configuration: .init(keys: Set(Value.first(count)))),
            group: permutations(preserving: classes),
            checking: .init(properties: Set(KeyedVisit<Value>.Machine.Property.allCases), checkDeadlock: false))
        #expect(found == nil, "\(found ?? "")")
    }

    @Test("every derived permutation commutes with the steps of a model with a distinguished key")
    func derivedGroupCommutesWithRootedVisit() throws {
        let keys = Value.first(4)
        let classes = try #require(try declaredKeySymmetryClasses(rootedVisitExport(keys: 4)))
        let machines = try RootedVisit<Value>.Machine.initialMachines(configuration: .init(keys: Set(keys), first: keys[0]))
        let checking = ModelChecks<RootedVisit<Value>.Machine.Property>(
            properties: Set(RootedVisit<Value>.Machine.Property.allCases), checkDeadlock: false)
        let found = try firstNonCommutingRenaming(machines, group: permutations(preserving: classes), checking: checking)
        #expect(found == nil, "\(found ?? "")")
        // The witness is not vacuous: the full group over Key moves `first` and does not commute.
        let full = try firstNonCommutingRenaming(machines, group: permutations(preserving: [keys.map(\.description)]),
                                                 checking: checking)
        #expect(full != nil)
    }
}
