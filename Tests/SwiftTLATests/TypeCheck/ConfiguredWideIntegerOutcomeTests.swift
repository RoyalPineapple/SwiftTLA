@testable import CheckFixtures
import SwiftTLA
import SwiftTLACompiler
import SwiftTLACompilerSupport
import Testing
import UpstreamParity

struct ConfiguredWideIntegerOutcomeTests {
    @Test("Configured output retains successful wide additions")
    func wideValuesCommit() throws {
        var machine = try ConfiguredWideIntegerSuccessModel.Machine.makeMachine()
        try machine.send(.add)
        #expect(machine.state.small == 2_147_483_648)
        #expect(machine.state.maximum == Int.max)
        #expect(machine.state.committed)
        typealias Machine = ConfiguredWideIntegerSuccessModel.Machine
        let request = CheckRequest<Machine>("wideSuccess", checking: Set(Machine.Property.allCases))
        let rendered = try checkedScenario(request, in: "../CheckFixtures/ConfiguredWideIntegerOutcomeFixtures.swift")
        try retainConfiguredOutput(rendered.tlaBundle)
        #expect(rendered.invariantNames.contains("CommittedValues"))
    }

    @Test("Configured output selects checking for a reached wide addition overflow")
    func wideOverflowSelectsEvaluationChecking() throws {
        let turn = try CheckedTurn(machine: GeneratedMixedPrefixOverflowModel.Machine.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        try retainConfiguredOutput(turn.bundle)
        let checks = turn.bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") }
        #expect(Set(checks) == ["INVARIANT TypeOK", "INVARIANT choose_defined"])
        #expect(turn.bundle.tla.contains("integerOverflow.addition"))
    }

    @Test("Configured integer inputs without a domain bind the selected wide integer values")
    func wideIntegerParameterBindings() throws {
        let scenario = try #require(ConfiguredWideIntegerParameterModel.scenarios().first)
        let rendered = try checkedScenario(scenario, in: "../CheckFixtures/ConfiguredWideIntegerOutcomeFixtures.swift")
        try retainConfiguredOutput(rendered.tlaBundle)
        let cfg = try #require(rendered.tlaBundle.root.cfg)
        for (name, value) in [("increment", 2), ("ceiling", Int.max)] {
            let assignment = try #require(cfg.split(separator: "\n").first { $0.hasPrefix("CONSTANT \(name) <- ") })
            let definition = try #require(assignment.split(separator: " ").last)
            #expect(rendered.tlaBundle.root.tla.contains("\(definition) == \(ConfiguredInt64.literal(value))"))
        }
    }

    @Test("Linked integer refinements keep the same words for each substituted value")
    func integerRefinementSubstitutions() throws {
        typealias Machine = ConfiguredWideIntegerRefinementSource.Machine
        let request = CheckRequest<Machine>("projection", checking: Set(Machine.Property.allCases))
        let linked = try checkedScenario(request, in: "../CheckFixtures/ConfiguredWideIntegerOutcomeFixtures.swift")
        let abstract = try #require(linked.tlaBundle.imports.first { $0.name == "ConfiguredWideIntegerSuccess" })
        #expect(linked.refinementNames == ["Projected"])
        #expect(linked.tlaBundle.tla.contains("Projected_target == INSTANCE ConfiguredWideIntegerSuccess"))
        #expect(linked.tlaBundle.tla.contains("small <- \(ConfiguredInt64.literal(0))"))
        #expect(linked.tlaBundle.tla.contains("maximum <- limit"))
        #expect(linked.tlaBundle.tla.contains("committed <- flag"))
        #expect(abstract.tla.contains("small = \(ConfiguredInt64.literal(0))"))
        #expect(abstract.tla.contains(ConfiguredInt64.declaration))
        #expect(linked.tlaBundle.usesConfiguredInt64)
    }

    // The armed `copy` overflows in the author's Swift method, where it stops the process, so it is not sent.
    @Test("Shared conditional arithmetic evaluates only its selected arm")
    func selectedArmDeterminesTheFailure() throws {
        var machine = try ConditionalArithmeticModel.Machine.makeMachine()
        try machine.send(.copy)
        #expect(machine.state.first == 2 && machine.state.second == 2)
        try machine.send(.arm)
        #expect(machine.state.armed)
        let turn = try CheckedTurn(machine: ConditionalArithmeticModel.Machine.self, in: "../CheckFixtures/ConfiguredWideIntegerOutcomeFixtures.swift")
        let program = try compiledFixture(ConditionalArithmeticModel.self, in: "../CheckFixtures/ConfiguredWideIntegerOutcomeFixtures.swift").program
        let bindings = program.expressionOutlining.definitions.flatMap(\.bindings)
        #expect(bindings.contains { $0.value.operation == .add && $0.uses.count == 2 })
        try retainConfiguredOutput(turn.bundle)
    }

    private func retainConfiguredOutput(_ bundle: TLAModuleBundle) throws {
        try #require(bundle.usesConfiguredInt64)
        for file in bundle.files {
            let stem = file.name.hasSuffix(".tla") ? String(file.name.dropLast(4)) : file.name
            Attachment.record(Array(file.tla.utf8), named: "\(stem).tla")
            if let cfg = file.cfg {
                Attachment.record(Array(cfg.utf8), named: "\(stem).cfg")
            }
        }
        _ = try #require(bundle.root.cfg)
    }
}
