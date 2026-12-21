import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ConstantStateClaimsTests {
    @Test("constant operators retain witnesses when their state arguments are unused")
    func preservesIgnoredStateArguments() throws {
        let predicates = TLASpec("ConstantPredicates") {
            DefineRecursive("Never", params: ["ignored"]) { StateExpr.value(.bool(false)) }
        }
        let value = Var<Int>("value")
        let target = Instance("Predicates", of: predicates)
        let source = TLASpec("IgnoredStateArgument") {
            Variable(value, 0)
            Action("stay") { value.stays }
            target
            Invariant("NeverHolds") { target.call("Never", value.stateExpr) }
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: source.compile()))
        #expect(program.behavior.invariants.count == 1)

        let checked = try CheckedTurn(source: """
            @TLALibrary enum Predicates {
                static func Never(_ ignored: Int) -> Bool { false }
                static func Positive(_ input: Int) -> Bool { input > 0 }
            }
            @TLAModel struct IgnoredStateArgument {
                private(set) var value = 0
                @Action mutating func stay() {}
                @Invariant var NeverHolds: Bool { Predicates.Never(value) }
                func wrapped(_ input: Int) -> Bool { Predicates.Never(input) }
                @Invariant var forwarded: Bool { wrapped(value) }
                @Invariant var unusedLocal: Bool {
                    let local = value
                    return false
                }
                @Invariant var usesValue: Bool { Predicates.Positive(value) }
            }
            """, declaration: "IgnoredStateArgument")
        #expect(try checked.definition("NeverHolds") == "Predicates_Never(value) /\\ value = value")
        #expect(try checked.definition("forwarded") == "wrapped(value) /\\ value = value")
        #expect(try checked.definition("unusedLocal").hasSuffix("/\\ value = value"))
        #expect(try checked.definition("usesValue") == "Predicates_Positive(value)")
    }

    @Test("constant claims retain their outcomes and initial-state witnesses")
    func preservesConstantPredicates() throws {
        for scenario in ConstantStateClaims.scenarios() {
            let run = try NativeScenarioRun(scenario, maximumStates: 4)
            try run.validateExpectations()
            let graph = try scenario.explore(maximumStates: 4)
            guard case .reached(let witness) = graph.reachabilityResults[.initialWitness] else {
                Issue.record("Expected a constant true reachability witness")
                continue
            }
            #expect(try graph.trace(to: witness).count == 1)
            #expect(graph.reachabilityResults[.absentWitness] == .unreachable)
            let rendered = try renderCorpusValidation(scenario)
            for predicate in ["trueInvariant == TRUE", "falseInvariant == FALSE", "initialWitness == TRUE",
                              "absentWitness == FALSE", "configuredWitness == enabled"] {
                #expect(rendered.tlaBundle.tla.contains(predicate + " /\\ value = value"))
            }
            for goal in ["initialWitness", "absentWitness", "configuredWitness"] {
                #expect(rendered.tlaBundle.tla.contains("\(goal)_unreached == ~\(goal)"))
                #expect(rendered.tlaBundle.cfg.contains("INVARIANT \(goal)_unreached"))
            }
            let goals = ["initialWitness", "absentWitness", "configuredWitness"]
            for goal in goals {
                let selected = try rendered.tlaBundle(checking: [goal], checkDeadlock: false)
                #expect(selected.cfg.contains("INVARIANT \(goal)_unreached"))
                for other in goals where other != goal {
                    #expect(!selected.cfg.contains("INVARIANT \(other)_unreached"))
                }
            }
        }
    }
}
