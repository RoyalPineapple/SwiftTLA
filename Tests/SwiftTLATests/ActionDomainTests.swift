import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion

struct ActionDomainTests {
    @Test("Selected record enabledness agrees with dispatch even when Swift equality ignores a field")
    func selectsByFormalRecordIdentity() throws {
        var machine = try SelectedRecordAction.Machine.makeMachine()
        let allowed = SelectedRecordAction.Packet(count: 1, ready: false)
        let outside = machine.state.query
        #expect(outside == allowed)
        let compilation = try syntaxSpecification(SelectedRecordAction.self, in: "ActionDomainFixtures.swift")
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let predicate = try #require(compilation.semantics.behavior.invariants.first)
        #expect(try !runtime.invariantHolds(predicate, in: initial))
        #expect(try !machine.isEnabled(.write(packet: outside)))
        #expect(try !machine.isEnabled(.probe))
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.probe) }
        #expect(machine.snapshot == before)
        try machine.send(.write(packet: allowed))
        try machine.send(.probe)
        #expect(machine.state.seen)
    }

    @Test("Deep set operations preserve argument membership, grouping and the following action")
    func dispatchesNestedSetDomain() throws {
        var machine = try NestedSetActionDomain.Machine.makeMachine(configuration: .init(limit: 3))
        #expect(Set(try machine.actionCandidates()) == [.select(item: 2), .select(item: 3), .reset])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.select(item: 1)) }
        try machine.send(.select(item: 2))
        #expect(machine.state.value == 2)
        try machine.send(.reset)
        #expect(machine.state.value == 0)
    }

    @Test("a bound enabledness query checks its domain and only executes the requested action argument")
    func checksOnlyRequestedArgument() throws {
        let spec = TLASpec(name: "BoundEnabledness", variables: [.init(name: "value", initial: .int(0))],
            actions: [.init(name: "divide", body: .assign(.named("value"), .integerDivide(.int(1), .variable("by"))),
                bindings: [.init(name: "by", values: [.int(0), .int(1)])])],
            invariants: [
                .init(name: "Valid", body: .enabledAction("divide", argument: .int(1))),
                .init(name: "Outside", body: .enabledAction("divide", argument: .int(2))),
                .init(name: "Fails", body: .enabledAction("divide", argument: .int(0)))
            ])
        let compilation = try spec.compile()
        let runtime = CompiledRuntime(compilation: compilation)
        let state = try #require(try runtime.initialStates().first)
        let checks = compilation.semantics.behavior.invariants
        #expect(try runtime.invariantHolds(checks[0], in: state))
        #expect(try !runtime.invariantHolds(checks[1], in: state))
        #expect(throws: EvalError.divisionByZero) { try runtime.invariantHolds(checks[2], in: state) }
    }

    @Test("enabled-action dependencies in domains determine evaluation order")
    func ordersDomainDependencies() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .ifThenElse(.enabledAction("ready"),
                    .setLiteral([.int(1)]), .setLiteral([])), generatedSwiftType: "Int")
            ]),
            ("ready", .guard_(.value(.bool(true))), [])
        ])
        let compilation = try spec.compile()
        let behavior = compilation.semantics.behavior
        #expect(behavior.enabledActionIndices == [1, 0])
        #expect(behavior.enabledActionDependencies[behavior.actions[0].id] == [behavior.actions[1].id])
    }

    @Test("enabled-action cycles through domains fail compilation")
    func rejectsDomainCycle() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .ifThenElse(.enabledAction("select"),
                    .setLiteral([.int(1)]), .setLiteral([])), generatedSwiftType: "Int")
            ])
        ])
        do {
            _ = try spec.compile()
            Issue.record("Expected a cyclic action-domain dependency diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .cyclicActionEnabledness)
        }
    }

    @Test("an action binding is not in scope in its own domain")
    func rejectsSelfReference() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            actions: [("select", .assign(.named("value"), .variable("member")),
                [ActionBinding(name: "member", domain: .variable("member"), generatedSwiftType: "Int")])])
        #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
    }

    @Test("an action domain must have the declared member type")
    func rejectsIncompatibleDomain() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            actions: [("select", .assign(.named("value"), .variable("member")),
                [ActionBinding(name: "member", domain: .integerRange(.int(1), .int(3)),
                    generatedSwiftType: "Bool")])])
        let compilation = try spec.compile()
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }

    @Test("action domains retain parameter bindings through enumeration")
    func enumeratesConfiguredDomain() throws {
        let reference = ParameterReference(name: "limit")
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))],
            actions: [("select", .assign(.named("value"), .variable("member")),
                [ActionBinding(name: "member", domain: .integerRange(.int(1), .parameter(reference)),
                    generatedSwiftType: "Int")])])
        spec.parameters = [.init(reference: reference, swiftType: "Int",
            domain: .integerRange(.int(0), .int(3)))]
        let compilation = try spec.compile()
        let parameter = try #require(compilation.layout.parameters.first)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(program.behavior.actions.first)
        let domain = try #require(action.bindings.first).domain
        #expect(domain.operation == .integerRange)
        #expect(domain.resultType == .set(.int))
        #expect(domain.children.map(\.resultType) == [.int, .int])
        #expect(domain.children.last?.operation == .boundValue(parameter.binder))
        let initial = try CompiledState(values: [.integer(0)], layout: compilation.layout, identity: compilation.identity)
        let variable = try #require(compilation.layout.testVariableID(named: "value"))
        #expect(action.bindings[0].literalMembers == nil)
        #expect(action.bindings[0].domain == domain)
        for limit in [0, 1, 3] {
            let enumerator = CompiledActionEnumerator(state: initial) { expression, bindings in
                try CompiledEvaluator(state: initial, operators: compilation.semantics.operators,
                    bindings: bindings.binding(.integer(limit), to: parameter.binder)).evaluate(expression)
            }
            let successors = try enumerator.enumerateSuccessors(action)
            #expect(successors.count == limit)
            #expect(successors.map(\.arguments) == (0..<limit).map { [.integer($0 + 1)] })
            #expect(try successors.map { try $0.state.value(for: variable) } == (0..<limit).map { .integer($0 + 1) })
        }
        let transformed = action.map { expression in
            expression == domain ? .init(operation: .value(.integer(1)), resultType: .int, children: []) : expression
        }
        let invalid = CompiledActionEnumerator(state: initial) { expression, bindings in
            try CompiledEvaluator(state: initial, operators: compilation.semantics.operators,
                bindings: bindings).evaluate(expression)
        }
        #expect(throws: EvalError.expected(.set, actual: [.integer(1)])) {
            try invalid.enumerate(transformed)
        }
    }
}
