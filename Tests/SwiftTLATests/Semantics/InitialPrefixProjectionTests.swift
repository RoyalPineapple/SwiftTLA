import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// Which initialized fields a generated machine can project for an initial failure, and their values.
struct InitialPrefixProjectionTests {
    private typealias Model = BranchingInitialPrefixModel

    @Test("Initializers that cannot fail project no earlier field")
    func infallibleInitializersProjectNothing() throws {
        let ordinals = try projectedOrdinals(ManyVariableInitialStateModel.self, in: "GeneratedInitialStateNestingFixtures.swift")
        #expect(ordinals.isEmpty)
    }

    @Test("Several fallible initializers and a selected invariant project each earlier field once")
    func eachFieldIsProjectedOnce() throws {
        let ordinals = try projectedOrdinals(Model.self, in: "InitialPrefixProjectionFixtures.swift")
        // The five authored fields and the control field.
        #expect(ordinals.sorted() == ["0", "1", "2", "3", "4", "5"])
    }

    @Test("Each failed branch keeps its own complete prefix after its siblings finish")
    func failedBranchesKeepTheirPrefixes() throws {
        let outcomes = try Model.Machine.initialOutcomes()
        #expect(outcomes.states.map(\.state) == [
            .init(base: 1, label: 7, quotient: 6, branch: 1, remainder: 10),
            .init(base: 2, label: 7, quotient: 3, branch: 0, remainder: 10)
        ])
        let failures = outcomes.failures
        try #require(failures.count == 3)
        #expect(failures.map(\.failure) == [.divisionByZero, .divisionByZero, .divisionByZero])
        #expect(failures.map(\.site) == [.initializer(2), .initializer(4), .selectedInvariant])
        let expected = try [
            prefix([("base", .int(0)), ("label", .int(7))]),
            prefix([("base", .int(1)), ("label", .int(7)), ("quotient", .int(6)), ("branch", .int(0))]),
            prefix([("base", .int(2)), ("label", .int(7)), ("quotient", .int(3)), ("branch", .int(1)),
                ("remainder", .int(5)), ("pc", .string("stay"))])
        ]
        // Read the last failure first. No projection changes the prefix it extends.
        for index in failures.indices.reversed() {
            #expect(try failures[index].formalBindingsBeforeFailure() == expected[index])
            #expect(try failures[index].formalBindingsBeforeFailure() == expected[index])
        }
    }

    @Test("A selected start visits only its own branch")
    func selectedStarts() throws {
        let valid = Model.State(base: 2, label: 7, quotient: 3, branch: 0, remainder: 10)
        #expect(try Model.Machine.makeMachine(valid).state == valid)
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try Model.Machine.makeMachine(Model.State(base: 2, label: 7, quotient: 4, branch: 0, remainder: 10))
        }
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try Model.Machine.makeMachine(Model.State(base: 0, label: 7, quotient: 3, branch: 0, remainder: 10))
        }
    }

    private func prefix(_ entries: [(String, TLAValue)]) throws -> TLAStateProjection {
        try TLAStateProjection(validating: entries.map { name, value in
            .init(token: try #require(TLAStateProjection.Token(validating: name)), value: value)
        })
    }

    private func projectedOrdinals<Subject>(_ model: Subject.Type, in fixture: String) throws -> [String] {
        let machine = try #require(try compiledFixture(model, in: fixture).nativeMembers()
            .compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let initial = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_initialStates" })
        let calls = IdentityStepSites(viewMode: .sourceAccurate)
        calls.walk(initial)
        return try calls.calls["_nativeFormalProjectionEntry", default: []].map { call in
            try #require(call.arguments.first { $0.label?.text == "at" }).expression.trimmedDescription
        }
    }
}
