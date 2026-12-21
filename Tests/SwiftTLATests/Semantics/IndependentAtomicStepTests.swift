import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity
@testable import SwiftTLA

struct IndependentAtomicStepTests {
    private func model(_ name: String, _ source: String) throws -> Model {
        try checkedModel(source: source, declaration: name)
    }

    @Test("independent integer overflow retains an earlier write even when a later assignment replaces it")
    func retainsPrecedingWritesOnOverflow() throws {
        let program = try model("IndependentOverflow", """
            @TLAModel
            struct IndependentOverflow {
                private(set) var unread: Int = 0
                private(set) var total: Int = 9223372036854775807

                @Action mutating func next() {
                    unread = 7
                    total = total + 1
                    unread = 0
                }
            }
            """)
        let output = try program.exportedForComparison()
        let action = try #require(output.identifiers.actions.first { $0.value == "next" }).key
        let report = try #require(output.checks.actionFailure[action]).text
        let writes = try #require(output.checks.actionBefore[action]).text
        let sites = try #require(output.checks.actionSites[action]).text
        let rows = output.tla.split(separator: "\n")
        let operands = try #require(rows.first { $0.hasPrefix("\(report) == ") })
        #expect(operands.contains(#""integerOverflow.addition", <<total, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>>>"#))
        let before = try #require(rows.first { $0.hasPrefix("\(writes) == ") })
        let seven = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 7>>"#
        let binding = try #require(before.firstMatch(of: #/LET (__write[0-9]*) == /#))
        #expect(before == "\(writes) == LET \(binding.1) == \(seven) IN <<\(binding.1)>>")
        let site = try #require(rows.first { $0.hasPrefix("\(sites) == ") })
        #expect(site.contains("site |-> 1, target |-> 1, before |-> <<[binding |-> 0, target |-> 0]>>"))
    }

    @Test("per-instance fairness on typed independent steps retains each action binding")
    func perInstanceFairness() throws {
        let compiled = try model("FairIndependentStep", """
            @TLAModel
            struct FairIndependentStep {
                private(set) var value: Int = 0

                @Fair(.each) @Action mutating func next(@In(Set<Int>([1, 2])) member: Int) {
                    value = member
                }

                @Fair(.strong, .each) @Action mutating func other(@In(Set<Int>([1, 2])) member: Int) {
                    value = member
                }
            }
            """)
        #expect(compiled.actions.map(\.fairness) == [.weakEach, .strongEach])
        let module = try compiled.exportedForComparison().tla
        #expect(module.contains(#"(\A member \in {1, 2} : WF_value(next(member)))"#))
        #expect(module.contains(#"(\A member \in {1, 2} : SF_value(other(member)))"#))
    }

    @Test("a fairness rule for each member gives every member one obligation over the step disjunction")
    func perMemberActionDisjunctionFairness() throws {
        let source = """
            @TLAModel
            struct FairPerMemberDisjunction {
                private(set) var value: Int = 0

                @Action mutating func next(@In(Set<Int>([1, 2])) member: Int) {
                    value = member
                }

                @Action mutating func other(@In(Set<Int>([1, 2])) member: Int) {
                    value = member + 1
                }

                @Fairness func weakProgress(@In(Set<Int>([1, 2])) member: Int) -> FairnessRule<Action> {
                    .weak(anyOf: [.next(member: member), .other(member: member)])
                }

                @Fairness func strongProgress(@In(Set<Int>([1, 2])) member: Int) -> FairnessRule<Action> {
                    .strong(anyOf: [.next(member: member), .other(member: member)])
                }
            }
            """
        let program = try model("FairPerMemberDisjunction", source)
        let module = try program.exportedForComparison().tla
        #expect(program.fairnessGroups.map(\.strong) == [false, true])
        for (group, rule) in [("weakProgress", "WF"), ("strongProgress", "SF")] {
            let header = try #require(module.split(separator: "\n").first { $0.hasPrefix("\(group)(") })
            let binder = try #require(header.firstMatch(of: #/\((\w+)\) ==/#)).1
            #expect(module.contains("\(header)\n    \\/ next(\(binder))\n    \\/ other(\(binder))\n"))
            #expect(module.contains("(\\A \(binder) \\in {1, 2} : \(rule)_value(\(group)(\(binder)))"))
        }
        let changed = source.replacingOccurrences(of: "func other(@In(Set<Int>([1, 2]))", with: "func other(@In(Set<Int>([1, 3]))")
        try #require(changed != source)
        let invalid = Gate.check(source: changed, file: "FairPerMemberDisjunction.swift")
        #expect(invalid.models.isEmpty)
        #expect(invalid.diagnostics.contains { $0.message.contains("same population") })
    }

    @Test("strong anyOf fairness exports one strong disjunction obligation")
    func strongActionDisjunctionFairness() throws {
        let compiled = try model("StrongActionDisjunction", """
            @TLAModel
            struct StrongActionDisjunction {
                private(set) var value: Int = 0

                @Action mutating func next() { value = 1 }

                @Action mutating func other() { value = 2 }

                @Fairness var progress: FairnessRule<Action> { .strong(anyOf: [.next, .other]) }
            }
            """)
        let group = try #require(compiled.fairnessGroups.first)
        #expect(group.strong && group.actions == [0, 1])
        let module = try compiled.exportedForComparison().tla
        #expect(module.components(separatedBy: "SF_").count == 2)
        #expect(module.contains("SF_value(progress)"))
        #expect(module.contains("progress ==\n    \\/ next\n    \\/ other\n"))
    }

    @Test("top-level steps preserve ordered writes without generated control state")
    func independentExecution() throws {
        let path = "../../Sources/UpstreamParity/ValidationModels/IndependentAtomicSteps.swift"
        let source = try String(contentsOf: testSourceFile(path), encoding: .utf8)
        let checked = try model("IndependentAtomicSteps", source)
        #expect(checked.processes.isEmpty)
        #expect(checked.fields.map(\.name.swift) == ["value", "copied"])
        #expect(checked.actions.map(\.name.swift) == ["advance", "reset", "choose", "blocked", "rollback"])
        var machine = try IndependentAtomicSteps.Machine.makeMachine()
        #expect(try !machine.isEnabled(.reset))
        #expect(try !machine.isEnabled(.blocked))
        #expect(try !machine.isEnabled(.rollback))
        try machine.send(.advance)
        #expect(machine.state.value == 1 && machine.state.copied == 1)
        try machine.send(.advance)
        #expect(machine.state.value == 2 && machine.state.copied == 2)
        #expect(try !machine.isEnabled(.advance))
        try machine.send(.reset)
        #expect(machine.state.value == 0 && machine.state.copied == 0)
    }

    @Test("native exploration retains all choices, guards, and compiler-owned assertions")
    func completeScenario() throws {
        let scenario = try #require(IndependentAtomicSteps.scenarios().first)
        let run = try NativeScenarioRun(scenario, maximumStates: 20)
        try run.validateExpectations()
        let graph = try scenario.explore(maximumStates: 20)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 5)
        let initial = try #require(graph.initialStates.first)
        let choices = graph.transitions[initial, default: []].filter { $0.action == .choose }
        #expect(Set(choices.map { $0.target.state.value }) == [1, 2])
        #expect(graph.safetyViolations.isEmpty)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT advance_defined"))
        #expect(!rendered.tlaBundle.tla.contains("Terminating =="))
        let path = "../../Sources/UpstreamParity/ValidationModels/IndependentAtomicSteps.swift"
        let file = testSourceFile(path)
        let checked = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(checked.diagnostics.isEmpty)
        let exported = try #require(checked.models.first).exportedForComparison()
        #expect(exported.tla == rendered.tlaBundle.tla)
        #expect(rendered.invariantNames.contains("__step_assert_advance_0"))
        let checks = try #require(exported.checks.assertionChecks.first { $0.key.text == "advance" }?.value)
        try #require(checks.count == 1)
        let assertion = checks[0].text
        #expect(rendered.violationOperator(for: "__step_assert_advance_0") == assertion)
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT \(assertion)\n"))
        let rows = rendered.tlaBundle.tla.split(separator: "\n")
        for name in ["advance_defined", assertion] {
            let condition = try #require(rows.first { $0.hasPrefix("\(name) == value < 2 => ") })
            let names = condition.matches(of: #/LET (__write[0-9]*) == /#).map { $0.1 }
            try #require(names.count == 2)
            #expect(names[0] != names[1])
            #expect(condition.contains("LET \(names[0]) == value + 1 IN LET \(names[1]) == \(names[0]) IN \(names[0]) <= 2"))
        }
    }
}
