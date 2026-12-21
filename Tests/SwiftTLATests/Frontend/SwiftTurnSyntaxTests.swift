import Foundation
import SwiftTLA
import SwiftTLAGateCore
import Testing
@testable import SwiftTLACompiler

struct SwiftTurnSyntaxTests {
    private static func model(body: String) -> String {
        """
        @TLAModel struct SyntaxProbe {
            enum LegacyProcedure: String, CaseIterable, Sendable { case advance }
            private(set) var value = 0

            @Action mutating func update() {
                \(body)
            }
        }
        """
    }

    @Test func ordinarySwiftControlAndAssignmentsAreAccepted() throws {
        let source = Self.model(body: "let next = value + 1; if value == 0 { value = next } else { value += 1 }")
        let checked = Gate.check(source: source, file: "SyntaxProbe.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let model = try #require(checked.models.first)
        #expect(model.actions.map(\.name.swift) == ["update"])
        let compiled = try CompiledModel(source: source, declarationNamed: "SyntaxProbe")
        let generated = try compiled.nativeMembers()
        #expect(!generated.isEmpty)
    }

    @Test(arguments: [
        ("Assign", "Assign(value, to: value + 1)"),
        ("If", "If(value == 0) { value = 1 }"),
        ("Either", "Either { When(value == 0) { value = 1 }; When(value != 0) { value = 2 } }"),
        ("With", "With(1...2) { candidate in value = candidate }"),
        ("Call", "Call(LegacyProcedure.advance)")
    ])
    func oldBuilderStatementsAreRefusedAtTheirUse(_ callee: String, _ body: String) throws {
        let source = Self.model(body: body)
        let call = try #require(source.range(of: body))
        let start = source.utf8.distance(from: source.utf8.startIndex, to: call.lowerBound)
        let checked = Gate.check(source: source, file: "SyntaxProbe.swift")
        #expect(checked.models.isEmpty)
        let refusal = try #require(checked.diagnostics.first { $0.span.utf8.lowerBound == start }, "\(checked.diagnostics)")
        let fragment = String(decoding: Array(source.utf8)[refusal.span.utf8], as: UTF8.self)
        #expect(fragment.hasPrefix(callee), "\(fragment)")

        let diagnostic = try #require(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "SyntaxProbe")
        }
        #expect(diagnostic.sourceSpan.location == .utf8Offset(start), "\(diagnostic)")
        #expect(diagnostic.source.hasPrefix(callee), "\(diagnostic)")
    }
}
