import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// `_Updates` collects the outcomes of a step that can have several. A step with one outcome writes its state directly.
struct UpdateTypeEmissionTests {
    private func emission(of model: String, in file: String) throws -> (emitter: SwiftEmitter, members: [DeclSyntax]) {
        let source = Parser.parse(source: try String(contentsOf: testSourceFile(file), encoding: .utf8))
        let declaration = try #require(source.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == model })
        return try emission(of: ModelSourceCompiler.parseAndVerify(declaration))
    }

    private func emission(of compilation: MacroCompilation) throws -> (emitter: SwiftEmitter, members: [DeclSyntax]) {
        var emitter = SwiftEmitter(model: compilation)
        let members = try emitter.machineMembers()
        return (emitter, members)
    }

    private func emission(of specification: TLASpec, branchLocations: [Int: String] = [:]) throws -> [DeclSyntax] {
        try specificationEmission(of: specification, branchLocations: branchLocations).members
    }

    /// A specification has no authored struct, so its machine keeps generated step bodies and, where a step collects
    /// several outcomes, the update type. A struct model steps through the author's own methods and has neither.
    private func specificationEmission(
        of specification: TLASpec, branchLocations: [Int: String] = [:]
    ) throws -> (emitter: SwiftEmitter, members: [DeclSyntax]) {
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        var surface = GeneratedSurface(typeName: specification.name)
        surface.branchLocations = branchLocations
        return try emission(of: MacroCompilation(program: program, surface: surface))
    }

    /// The fixture's `UpdateTypeTurnstile` as a specification: two steps with one outcome each.
    private var turnstile: TLASpec {
        TLASpec(name: "UpdateTypeTurnstile", variables: [
            .init(name: "passes", initial: .int(0)),
            .init(name: "fare", initial: .int(3)),
            .init(name: "gate", initial: .int(0))
        ], actions: [
            .init(name: "Pay", body: .and(
                .guard_(.and(.equal(.variable("gate"), .value(.int(0))), .lessThan(.variable("passes"), .value(.int(2))))),
                .and(.assign(.named("gate"), .value(.int(1))), .and(.unchanged(.named("passes")), .unchanged(.named("fare")))))),
            .init(name: "Pass", body: .and(
                .guard_(.equal(.variable("gate"), .value(.int(1)))),
                .and(.assign(.named("gate"), .value(.int(0))),
                     .and(.assign(.named("passes"), .add(.variable("passes"), .value(.int(1)))), .unchanged(.named("fare"))))))
        ], invariants: [])
    }

    /// The fixture's `UpdateTypeDispenser` as a specification: `Restock` has one outcome, `Serve` one for each amount.
    private var dispenser: TLASpec {
        TLASpec(name: "UpdateTypeDispenser", variables: [
            .init(name: "stock", initial: .int(2)),
            .init(name: "served", initial: .int(0)),
            .init(name: "serial", initial: .int(40))
        ], actions: [
            .init(name: "Restock", body: .and(
                .guard_(.equal(.variable("stock"), .value(.int(0)))),
                .and(.assign(.named("stock"), .value(.int(2))), .and(.unchanged(.named("served")), .unchanged(.named("serial")))))),
            .init(name: "Serve", body: .existsAction("amount", .integerRange(.value(.int(1)), .value(.int(2))), .and(
                .guard_(.lessOrEqual(.variable("amount"), .variable("stock"))),
                .and(.assign(.named("stock"), .subtract(.variable("stock"), .variable("amount"))),
                     .and(.assign(.named("served"), .variable("amount")), .unchanged(.named("serial")))))))
        ], invariants: [])
    }

    private func updateTypes(in members: [DeclSyntax]) -> [StructDeclSyntax] {
        members.compactMap { $0.as(StructDeclSyntax.self) }.filter { $0.name.text == "_Updates" }
    }

    private func functions(in members: [DeclSyntax]) -> Set<String> {
        Set(members.compactMap { $0.as(FunctionDeclSyntax.self)?.name.text })
    }

    @Test("A machine whose steps each have one outcome declares no update type and still takes every step")
    func singleOutcomeMachine() throws {
        let members = try emission(of: turnstile)
        #expect(functions(in: members).isSuperset(of: ["_step0", "_step1"]))
        #expect(updateTypes(in: members).isEmpty)

        var machine = try UpdateTypeTurnstile.Machine.makeMachine()
        let expected: [(action: UpdateTypeTurnstile.Action, passes: Int)] = [(.pay, 0), (.pass, 1), (.pay, 1), (.pass, 2)]
        for (action, passes) in expected {
            #expect(try machine.enabledActions() == [action])
            let successors = try machine.successors(for: action)
            try #require(successors.count == 1)
            try machine.step(action)
            #expect(machine.snapshot == successors[0].snapshot)
            #expect(machine.state.passes == passes)
            #expect(machine.state.fare == 3)
        }
        #expect(try machine.enabledActions().isEmpty)
    }

    @Test("A machine with one choosing step declares the update type once and keeps the other step direct")
    func mixedMachine() throws {
        let members = try emission(of: dispenser)
        let names = functions(in: members)
        #expect(names.isSuperset(of: ["_step0", "_visitUpdates1"]))
        #expect(names.isDisjoint(with: ["_visitUpdates0", "_step1"]))
        #expect(updateTypes(in: members).count == 1)

        let start = try UpdateTypeDispenser.Machine.makeMachine()
        #expect(try start.enabledActions() == [.serve])
        let served = try start.successors(for: .serve).map(\.state).sorted { $0.served < $1.served }
        #expect(served == [.init(stock: 1, served: 1, serial: 40), .init(stock: 0, served: 2, serial: 40)])
        var empty = try #require(try start.successors(for: .serve).first { $0.state.stock == 0 })
        #expect(try empty.enabledActions() == [.restock])
        try empty.step(.restock)
        #expect(empty.state == .init(stock: 2, served: 2, serial: 40))
    }

    @Test("Reading the enabledness of a direct step needs no update type")
    func enablednessOfDirectSteps() throws {
        let (_, members) = try emission(of: "EnablednessCounter", in: "StructEnablednessFixtures.swift")
        #expect(functions(in: members).isSuperset(of: ["_isEnabled0", "_isEnabled1"]))
        #expect(updateTypes(in: members).isEmpty)
    }

    @Test("A step that reads enabledness collects updates, also beside a direct step")
    func stepReadingEnabledness() throws {
        let members = try emission(of: TLASpec(name: "ReadsEnabledness", variables: [
            .init(name: "count", initial: .int(0))
        ], actions: [
            .init(name: "ready", body: .and(.guard_(.lessThan(.variable("count"), .value(.int(1)))), .unchanged(.named("count")))),
            .init(name: "advance", body: .and(.guard_(.enabledAction("ready")), .assign(.named("count"), .value(.int(1)))))
        ], invariants: []))
        #expect(functions(in: members).isSuperset(of: ["_step0", "_visitUpdates1"]))
        #expect(updateTypes(in: members).count == 1)
    }

    @Test("A machine without actions declares no update type and keeps its initial states")
    func actionlessMachine() throws {
        let members = try emission(of: TLASpec("StateOnly") { Variable(Var<Int>("count"), 0) })
        #expect(functions(in: members).contains("_initialStates"))
        #expect(updateTypes(in: members).isEmpty)
    }

    @Test("The authored branch locations do not depend on the update type")
    func branchLocationsOfDirectStep() throws {
        let location = #".init(file: "Gate.swift", line: 12, column: 5, endLine: 12, endColumn: 20)"#
        let members = try emission(of: TLASpec(name: "LocatedArm", variables: [
            .init(name: "count", initial: .int(0))
        ], actions: [
            .init(name: "advance", body: .and(
                .authoredGuard(.lessThan(.variable("count"), .value(.int(1))), armOffset: 4),
                .assign(.named("count"), .value(.int(1)))))
        ], invariants: []), branchLocations: [4: location])
        #expect(updateTypes(in: members).isEmpty)
        let locations = members.compactMap { $0.as(VariableDeclSyntax.self) }.filter {
            $0.bindings.first?.pattern.trimmedDescription == "authoredBranchLocations"
        }
        try #require(locations.count == 1)
        #expect(locations[0].modifiers.map(\.name.text) == ["public", "static"])
        #expect(locations[0].description.contains("4: \(location)"))
        // The direct step still reports the arm it reached.
        let visitor = try #require(members.compactMap { $0.as(FunctionDeclSyntax.self) }.first { $0.name.text == "_visitSuccessors0" })
        #expect(visitor.description.contains("arm: _arm"))
    }

    @Test("The generated members are rejected when the update type is missing, repeated or not needed")
    func updateTypeCardinality() throws {
        let (choosing, members) = try specificationEmission(of: dispenser)
        let updates = try #require(updateTypes(in: members).first.map { DeclSyntax($0) })
        try NativeStateConstruction.validate(members, using: choosing)
        let (direct, directMembers) = try specificationEmission(of: turnstile)
        try NativeStateConstruction.validate(directMembers, using: direct)

        let altered: [(members: [DeclSyntax], emitter: SwiftEmitter)] = [
            (members.filter { $0.as(StructDeclSyntax.self)?.name.text != "_Updates" }, choosing),
            (members + [updates], choosing),
            (directMembers + [updates], direct)
        ]
        for (index, (members, emitter)) in altered.enumerated() {
            do {
                try NativeStateConstruction.validate(members, using: emitter)
                Issue.record("Accepted the altered members \(index)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.hasPrefix("Invalid generated State construction: expected"), "\(error)")
            }
        }
    }
}
