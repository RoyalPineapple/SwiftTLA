import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct StructInitialSelectionTests {
    @Test("Preferred values follow same-type fields across formal renaming and reordered input rows")
    func preferredValuesFollowFields() throws {
        typealias Model = PreferredSelectionFields
        let preferred = try Model.Machine.makeMachine()
        #expect(preferred.state == .init(right: 1, left: 0))
        let projection = try preferred.formalProjection(of: preferred.snapshot)
        let renamedToken = try #require(TLAStateProjection.Token(validating: "RightFormal"))
        let leftToken = try #require(TLAStateProjection.Token(validating: "left"))
        #expect(projection.value(for: renamedToken) == .int(1))
        #expect(projection.value(for: leftToken) == .int(0))
        var afterCopy = preferred
        try afterCopy.send(.copyRight)
        #expect(afterCopy.state == .init(right: 1, left: 1))
        let swapped = try Model.Machine.makeMachine(.init(right: 0, left: 1))
        #expect(swapped.snapshot != preferred.snapshot)
        let starts = try Model.Machine.initialMachines()
        #expect(Set(starts.map(\.state)) == [
            .init(right: 0, left: 0), .init(right: 0, left: 1),
            .init(right: 1, left: 0), .init(right: 1, left: 1)
        ])

        let compiled = try compiledFixture(Model.self, in: "StructInitialSelectionFixtures.swift")
        var authored = compiled.parsedSpecification
        authored.preferredStart?.reverse()
        let reordered = try authored.compile()
        let renamed = try #require(reordered.layout.variables.first { $0.formalName == "RightFormal" })
        #expect(renamed.declaration.name == "right" && renamed.preferredValue == .integer(1))
        let left = try #require(reordered.layout.variables.first { $0.declaration.name == "left" })
        #expect(left.preferredValue == .integer(0))

        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: reordered))
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program,
            surface: GeneratedSurface(typeName: "PreferredSelectionFields")))
        let start = try #require(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "makeMachine" && $0.signature.parameterClause.parameters.isEmpty })
        let selected = start.body?.statements.first?.item.as(ReturnStmtSyntax.self)?.expression
        #expect(selected?.trimmedDescription == "try Self.makeMachine(State(right: 1, left: 0))")
    }

    @Test("An explicitly selected empty public state keeps the selected initializer path")
    func preservesEmptyPreferredStart() throws {
        var specification = TLASpec(name: "EmptyPreferredSelection", variables: [
            NamedVar(name: "hidden", initialization: .value(.int(0)), origin: .compiler)
        ], actions: [], invariants: [])

        func emittedDefault() throws -> String {
            let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            var emitter = SwiftEmitter(model: try MacroCompilation(program: program,
                surface: GeneratedSurface(typeName: "EmptyPreferredSelection")))
            let start = try #require(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }
                .first { $0.name.text == "makeMachine" && $0.signature.parameterClause.parameters.isEmpty })
            return try #require(start.body).trimmedDescription
        }

        #expect(try emittedDefault().contains("_completedInitialStates"))
        specification.preferredStart = []
        #expect(try emittedDefault().contains("return try Self.makeMachine(State())"))
    }

    @Test("The compiler rejects preferred starts with missing, foreign, or duplicate fields",
          arguments: ["missing", "foreign", "formalAlias", "duplicate"])
    func rejectsMalformedPreferredFieldBinding(change: String) throws {
        let compiled = try compiledFixture(PreferredSelectionFields.self, in: "StructInitialSelectionFixtures.swift")
        var authored = compiled.parsedSpecification
        var rows = try #require(authored.preferredStart)
        let field: String
        switch change {
        case "missing":
            field = rows.removeLast().field
        case "foreign":
            field = "foreign"
            rows[0].field = field
        case "formalAlias":
            field = "RightFormal"
            rows[0].field = field
        default:
            field = rows[0].field
            rows.append(rows[0])
        }
        authored.preferredStart = rows
        do {
            _ = try authored.compile()
            Issue.record("Accepted a malformed preferred start")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.path == "variables.\(field).preferredStart")
        }
    }
}
