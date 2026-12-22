import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAGateCore

struct StructInitialSelectionTests {
    @Test("Preferred values follow same-type fields across formal renaming")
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

        let fixture = testSourceFile("StructInitialSelectionFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "PreferredSelectionFields" })
        var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
        let start = try #require(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "makeMachine" && $0.signature.parameterClause.parameters.isEmpty })
        let selected = start.body?.statements.first?.item.as(ReturnStmtSyntax.self)?.expression
        #expect(selected?.trimmedDescription == "try Self.makeMachine(PreferredSelectionFields.initial)")
    }

    @Test("A model without state fields still starts from its declared preferred start")
    func preferredStartWithoutFields() throws {
        let declaration = try #require(Parser.parse(source: """
            @TLAModel struct Stateless {
                static var initial: State { State() }
                @Action mutating func tick() {}
            }
            """).statements.first?.item.as(StructDeclSyntax.self))
        // The checked model has no field to carry the preference.
        #expect(Gate.check(declaration: declaration).model?.fields.isEmpty == true)
        var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
        let start = try #require(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "makeMachine" && $0.signature.parameterClause.parameters.isEmpty })
        let selected = start.body?.statements.first?.item.as(ReturnStmtSyntax.self)?.expression
        #expect(selected?.trimmedDescription == "try Self.makeMachine(Stateless.initial)")
    }

    @Test("The compiler rejects preferred starts with missing, foreign, or duplicate fields", arguments: [
        ("right: 1", "Initialize every required State field and use only its stored field names."),
        ("right: 1, left: 0, foreign: 0", "Initialize every required State field and use only its stored field names."),
        ("RightFormal: 1, left: 0", "Initialize every required State field and use only its stored field names."),
        ("right: 1, left: 0, left: 1", "Name each initial State field once.")
    ])
    func rejectsMalformedPreferredFieldBinding(arguments: String, message: String) throws {
        let source = """
        @TLAModel struct Selection {
            @TLAName("RightFormal") private(set) var right: Int
            private(set) var left: Int
            init() { right = #anyOf(0...1); left = #anyOf(0...1) }
            static var initial: State { .init(\(arguments)) }
            @Action mutating func stay() throws { try #when(true) }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration)
            Issue.record("Accepted a malformed preferred start")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == message)
        }
    }
}
