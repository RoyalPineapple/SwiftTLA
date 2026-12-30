import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ActionDomainTests {
    @Test("An independent observation cannot contribute to a refused step's explanation")
    func independentProbe() throws {
        let guest = try SelectedRecordAction(configuredWith: .init())
        let outside = guest.query
        let refusals = RefusalReasons()
        try forEachSuccessor(of: 0, resuming: .init(picking: nil, refusals: refusals), { _, _ in
            #expect(try !guest.isEnabled(.write(packet: outside)))
            throw Refusal(reason: "Outer refusal")
        }, { _, _ in Issue.record("A refused step produced a successor") })
        #expect(refusals.reason == "Outer refusal")
    }

    @Test("Selected record enabledness agrees with dispatch by formal record identity")
    func selectsByFormalRecordIdentity() throws {
        var machine = try SelectedRecordAction(configuredWith: .init())
        let allowed = SelectedRecordAction.Packet(count: 1, ready: false)
        let outside = machine.query
        #expect(outside != allowed)
        #expect(try !machine.isEnabled(.write(packet: outside)))
        #expect(try !machine.isEnabled(.probe))
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "isEnabled(.action(.write(packet: query))) does not hold; packet is not one of its @In values")) { try machine.send(.probe) }
        #expect(machine.snapshot == before)
        try machine.send(.write(packet: allowed))
        try machine.send(.probe)
        #expect(machine.seen)
    }

    @Test("Deep set operations preserve argument membership, grouping and the following action")
    func dispatchesNestedSetDomain() throws {
        var machine = try NestedSetActionDomain(configuredWith: .init(limit: 3))
        #expect(try machine.actionCandidates() == [.select(item: 2), .select(item: 3), .reset])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "item is not one of its @In values")) { try machine.send(.select(item: 1)) }
        try machine.send(.select(item: 2))
        #expect(machine.value == 2)
        try machine.send(.reset)
        #expect(machine.value == 0)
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
            try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }

    @Test("action domains retain parameter bindings")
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
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(program.behavior.actions.first)
        let domain = try #require(action.bindings.first).domain
        #expect(domain.operation == .integerRange)
        #expect(domain.resultType == .set(.int))
        #expect(domain.children.map(\.resultType) == [.int, .int])
        #expect(domain.children.last?.operation == .boundValue(parameter.binder))
        #expect(action.bindings[0].literalMembers == nil)
        #expect(action.bindings[0].domain == domain)
    }
}
