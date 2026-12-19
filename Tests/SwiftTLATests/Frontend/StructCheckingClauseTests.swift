import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Struct checking clauses retain their distinct meanings")
struct StructCheckingClauseTests {
    private let fixture = "StructCheckingClauseFixtures.swift"

    @Test("A symmetry pair permutes its configured sets independently")
    func independentSymmetry() throws {
        let model = try compiledFixture(IndependentSymmetryCounter.self, in: fixture)
        let configuration = IndependentSymmetryCounter.Configuration(clients: [1, 2], keys: ["a", "b"])
        let bundle = try model.render(configuration: configuration).tlaBundle
        #expect(bundle.tla.contains("Symmindividual == Permutations(clients) \\union Permutations(keys)"))
        #expect(!bundle.cfg.contains("SYMMETRY"))
    }

    @Test("An invalid configuration fails either assumption before exploration")
    func invalidConfiguration() throws {
        for (lower, upper) in [(-1, 1), (2, 1)] {
            let scenario = CheckRequest<BoundedClauseCounter.Machine>("Invalid",
                configuration: .init(lower: lower, upper: upper), checking: [], deadlock: nil)
            #expect(throws: ExplorationError.assumptionViolated) {
                try scenario.explore(maximumStates: 6)
            }
        }
    }

    @Test("The first applicable constraint excludes the successor without disabling public dispatch")
    func explorationBoundary() throws {
        let model = try compiledFixture(BoundedClauseCounter.self, in: fixture)
        for (limit, states) in [(1, 2), (6, 4)] {
            let configuration = BoundedClauseCounter.Configuration(lower: 0, upper: limit)
            let scenario = CheckRequest<BoundedClauseCounter.Machine>("Boundary",
                configuration: configuration, checking: [], deadlock: nil)
            let report = try scenario.checkReport(maximumStates: 10)
            #expect(report.context.hasStateConstraint == true)
            #expect(report.context.traversal?.distinctStates == states)
            #expect(report.context.traversal?.retainedTransitions == states - 1)
            #expect(report.context.traversal?.exclusions.successorStateCandidates == 1)
            var machine = try BoundedClauseCounter.Machine.makeMachine(configuration: configuration)
            for _ in 0..<states { try machine.send(.advance) }
            #expect(machine.state.value == states)
            #expect(try !machine.satisfiesStateConstraint())
            let bundle = try model.render(validation: scenario).tlaBundle
            #expect(bundle.tla.contains("ASSUME"))
            #expect(bundle.cfg.contains("CONSTRAINT "))
        }
    }

    @Test("A stateless module evaluates only its assumptions, including false cases")
    func assumptionsOnly() throws {
        let model = try compiledFixture(EvenCapacity.self, in: fixture)
        for (value, expected) in [(0, false), (1, false), (2, true)] {
            let configuration = try EvenCapacity.Configuration(capacity: value)
            let scenario = AssumptionCheck("Even", model: EvenCapacity._modelDeclarationName,
                                           compilationIdentity: EvenCapacity._compilationIdentity,
                                           parameters: { try configuration.formalParameters() },
                                           evaluate: { try EvenCapacity.evaluateAssumptions(configuration: configuration) })
            #expect(try scenario.evaluateAssumptions().satisfied == expected)
            let bundle = try model.render(validation: scenario).tlaBundle
            #expect(bundle.tla.contains("ASSUME"))
            #expect(!bundle.tla.contains("VARIABLES"))
            #expect(!bundle.tla.contains("Init =="))
            #expect(!bundle.cfg.contains("NEXT"))
        }
        #expect(try ConstantArithmetic.evaluateAssumptions().satisfied)
    }

    @Test("A state read hidden in a derived property cannot become a configuration assumption")
    func rejectsStateRead() throws {
        let source = """
        @TLAModel struct Bad {
            var n = 0
            var empty: Bool { n == 0 }
            @Assumption var legal: Bool { empty }
            @TLAName("Inc") @Action mutating func inc() { n += 1 }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Bad")
            Issue.record("Accepted a state-dependent assumption")
        } catch let error as CompilationDiagnostic {
            #expect(error.code == .stateDependentAssumption)
            #expect(error.path == "assume[0]")
        }
    }

    @Test("Checking clauses are uniquely marked computed instance Booleans", arguments: [
        "@Assumption var rule: Int { 1 }",
        "@Constraint var rule = true",
        "@Assumption static var rule: Bool { true }",
        "@Assumption @Constraint var rule: Bool { true }",
        "@Constraint var rule: Bool { get { true } set {} }"
    ])
    func invalidShape(rule: String) {
        let source = """
        @TLAModel struct Bad {
            var n = 0
            \(rule)
            @TLAName("Inc") @Action mutating func inc() { n += 1 }
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "Bad")
        }
    }
}
