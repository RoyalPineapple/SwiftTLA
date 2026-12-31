import ModelRunSupport
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct StructInitialSelectionTests {
    @Test("Preferred values follow same-type fields across formal renaming")
    func preferredValuesFollowFields() throws {
        typealias Model = PreferredSelectionFields
        let preferred = try Model(configuredWith: .init())
        #expect(preferred == .init(right: 1, left: 0))
        let projection = try preferred.formalProjection(of: preferred.snapshot)
        let renamedToken = try #require(TLAStateProjection.Token(validating: "RightFormal"))
        let leftToken = try #require(TLAStateProjection.Token(validating: "left"))
        #expect(projection.value(for: renamedToken) == .int(1))
        #expect(projection.value(for: leftToken) == .int(0))
        var afterCopy = preferred
        try afterCopy.send(.copyRight)
        #expect(afterCopy == .init(right: 1, left: 1))
        let swapped = try Model(validating: .init(right: 0, left: 1))
        #expect(swapped.snapshot != preferred.snapshot)
        let starts = try Model.initialMachines()
        #expect(Set(starts) == [
            .init(right: 0, left: 0), .init(right: 0, left: 1),
            .init(right: 1, left: 0), .init(right: 1, left: 1)
        ])

        let fixture = testSourceFile("StructInitialSelectionFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "PreferredSelectionFields" })
        var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
        let startsWithSettings = try emitter.machineMembers().compactMap { $0.as(InitializerDeclSyntax.self) }.filter {
            $0.signature.parameterClause.parameters.map(\.firstName.text) == ["configuredWith"]
        }
        let start = try #require(startsWithSettings.first)
        #expect(start.body?.statements.first?.item.trimmedDescription == "try self.init(validating: PreferredSelectionFields.initial)")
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
            static var initial: Self { .init(\(arguments)) }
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

#if os(macOS) || os(Linux)
extension StructInitialSelectionTests {
    @Test("An enclosing action can build a selected machine but cannot choose an unbound start")
    func actionChoicesCannotSupplyInitialValues() async throws {
        let script = ChoiceScript()
        script.start([1, 0])
        let selected = try _pickInPlace(choices: script) { choices in
            let before = try _oneOf([7, 8], choices: choices)
            let machine = try PreferredSelectionFields(configuredWith: .init())
            let after = try _oneOf([9, 10], choices: choices)
            #expect(before == 8 && after == 9)
            return machine
        }
        #expect(selected == PreferredSelectionFields.initial)
        #expect(script.recorded(inside: nil) == RecordedChoice(taken: [1, 0], sizes: [2, 2], values: [.int(8), .int(9)]))
        expectTrap(.unboundStart, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            try _pickInPlace(choices: nil) { choices in
                _ = try _oneOf([7, 8], choices: choices)
                atTrap { PreferredSelectionFields() }
            }
        })
    }
}
#endif
