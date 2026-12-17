import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

/// Each test changes one generated use that a marker types, then repeats the change after it neutralizes that marker.
/// `validate` is the structural check that an ordinary macro build also runs, so it shows whether the marker is the only defence.
extension ExecutableFieldIdentityTests {
    @Test("Only the occurrence of a literal separates it from another literal of the same type")
    func literalOccurrenceMarker() throws {
        let expansion = try MarkedExpansion(NestedFieldIdentityFixtures.model, name: NestedFieldIdentityFixtures.modelName,
            expanded: expandedModel(NestedFieldIdentityFixtures.model))
        let source = expansion.source
        // `ge = (y + 2) >= x` comes before `eq = (x - delta) == 3`.
        let uses = try stepUses(named: expansion.step("compare"), in: source, modelName: expansion.name)
        let comparisons = uses.calls["_nativeFieldEqual", default: []]
        try #require(comparisons.count == 1)
        let arguments = Array(comparisons[0].arguments)
        try #require(arguments.map { $0.label?.text } == [nil, "from", nil, "from", "at"])
        let three = arguments[2].expression.trimmedDescription
        let literal = try #require(uses.initializers[three]?.as(FunctionCallExprSyntax.self))
        try #require(literal.arguments.first?.expression.trimmedDescription.hasPrefix("3 as ") == true)
        let twos = uses.initializers.filter { _, value in
            guard let call = value.as(FunctionCallExprSyntax.self),
                  call.calledExpression.trimmedDescription == "SwiftTLA._nativeFieldLiteral" else { return false }
            return call.arguments.first?.expression.trimmedDescription.hasPrefix("2 as ") == true
        }
        try #require(twos.count == 1)
        let two = try #require(twos.first)
        let otherLiteral = try #require(two.value.as(FunctionCallExprSyntax.self))
        let authoredSite = try site(of: literal)
        let otherSite = try site(of: otherLiteral)
        let authoredOrigin = arguments[3].expression.trimmedDescription
        try #require(authoredOrigin.contains(authoredSite))
        let otherOrigin = authoredOrigin.replacingOccurrences(of: authoredSite, with: otherSite)

        var mutant = replacing(arguments[3].expression, with: otherOrigin, in: source)
        mutant = replacing(arguments[2].expression, with: two.key, in: mutant)
        // Keep the authored literal used, so that an unused-value warning cannot reject the change.
        mutant = replacing(literal, with: "\(literal.trimmedDescription)\n_ = \(three)", in: mutant)
        func withoutMarker(_ source: String) throws -> String {
            try replacingMarker(authoredSite, with: "private typealias \(authoredSite) = \(otherSite)", in: source, expansion)
        }
        try checkMarker(expansion, mutant: mutant, diagnostic: "_nativeFieldEqual", withoutMarker: withoutMarker)
        try expectDifferentOutcome(withoutMarker(mutant), client: NestedFieldIdentityFixtures.client,
            original: source, message: "Nested operands matched two starts, six commits, and four first failures")
    }

    @Test("Only the declared operand of a unary operation rejects another token with its matching metatype")
    func unaryOperandMarker() throws {
        let expansion = try MarkedExpansion(NestedFieldIdentityFixtures.model, name: NestedFieldIdentityFixtures.modelName,
            expanded: expandedModel(NestedFieldIdentityFixtures.model))
        let source = expansion.source
        let uses = try stepUses(named: expansion.step("compare"), in: source, modelName: expansion.name)
        let negations = uses.calls["_nativeFieldNot", default: []]
        try #require(negations.count == 1)
        let arguments = Array(negations[0].arguments)
        try #require(arguments.map { $0.label?.text } == [nil, "from", "at"])
        // `inverted = !le` reads the second write of the action.
        try #require(arguments[0].expression.trimmedDescription == "_write1")
        let ready = try expansion.entry("ready")
        let capture = try #require(uses.initializers[ready]?.as(FunctionCallExprSyntax.self))
        let field = try #require(capture.arguments.last?.expression.trimmedDescription)
        try #require(field.hasSuffix(".self"))
        let readyOrigin = "SwiftTLA._NativeEntry<\(field.dropLast(".self".count))>"
        let negation = try site(of: negations[0])

        var mutant = replacing(arguments[1].expression, with: "\(readyOrigin).self", in: source)
        mutant = replacing(arguments[0].expression, with: ready, in: mutant)
        try expectRejection(mutant, expansion, diagnostic: "_nativeFieldNot")
        // The protocol requires an operand. A site that repeats what the call passes is a site without an independent operand.
        let accepted = try replacingMarker(negation, with: """
            private enum \(negation): SwiftTLA._NativeFieldUnarySite { typealias Operand = \(readyOrigin) }
            """, in: mutant, expansion)
        let compiled = try compileExpansion(accepted)
        #expect(compiled.status == 0, "\(compiled.output)")
        try expectDifferentOutcome(accepted, client: NestedFieldIdentityFixtures.client,
            original: source, message: "Nested operands matched two starts, six commits, and four first failures")
    }

    @Test("Only the terminal position stops a collection write from reaching the live state before a later failure")
    func terminalPositionMarker() throws {
        let expansion = try MarkedExpansion(CollectionFieldIdentityFixtures.model, name: CollectionFieldIdentityFixtures.modelName,
            expanded: expandedModel(CollectionFieldIdentityFixtures.model))
        let source = expansion.source
        // `removeThenFail` removes a member in the live buffer, then overflows.
        let action = try expansion.action("removeThenFail")
        let uses = try stepUses(named: expansion.step("removeThenFail"), in: source, modelName: expansion.name)
        let publications = uses.calls["_nativePublishFieldMutation", default: []]
        try #require(publications.count == 1)
        let publication = publications[0]
        let scope = try #require(publication.arguments.last)
        try #require(publication.arguments.first?.expression.trimmedDescription == "_write0")
        try #require(scope.label?.text == "in" && scope.expression.trimmedDescription == "_scope2")
        let advance = try #require(uses.initializers["_scope1"])
        let call = publication.trimmedDescription
        try #require(call.components(separatedBy: "_scope2").count == 2)
        let early = call.replacingOccurrences(of: "_scope2", with: "_scope1")

        var mutant = replacing(publication, with: "", in: source)
        mutant = replacing(advance, with: "\(advance.trimmedDescription)\n\(early)", in: mutant)
        func withoutMarker(_ source: String) throws -> String {
            let name = "_FieldPosition\(action.ordinal)_1"
            let position = try marker(name, in: source, expansion)
            let conformances = try #require(position.inheritanceClause?.inheritedTypes)
            return replacing(conformances, with: "\(conformances.trimmedDescription), SwiftTLA._NativeTerminalWritePosition", in: source)
        }
        try checkMarker(expansion, mutant: mutant, diagnostic: "_NativeTerminalWritePosition", withoutMarker: withoutMarker)
        try expectDifferentOutcome(withoutMarker(mutant), client: CollectionFieldIdentityFixtures.client,
            original: source, message: "Collection outcomes matched two starts, four commits, and four rollbacks")
    }

    private struct MarkedExpansion {
        let name: String
        let source: String
        let compilation: MacroCompilation

        init(_ authored: String, name: String, expanded: String) throws {
            self.name = name
            source = expanded
            compilation = try ModelSourceCompiler.parseAndVerify(Self.model(name, in: authored))
            try validate(expanded)
        }

        static func model(_ name: String, in source: String) throws -> StructDeclSyntax {
            try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
                .first { $0.name.text == name })
        }

        func validate(_ source: String) throws {
            try FieldIdentityProjection.validate(in: Self.model(name, in: source), for: compilation)
        }

        func action(_ name: String) throws -> ActionID {
            try #require(compilation.program.behavior.actions.first { $0.declaration.name == name }).id
        }

        func step(_ name: String) throws -> String { "_step\(try action(name).ordinal)" }

        func entry(_ field: String) throws -> String {
            let variable = try #require(compilation.program.layout.variables.first { $0.declaration.name == field })
            return "_entry\(variable.id.ordinal)"
        }
    }

    /// The last argument of a typed operation names its site as `Site.self`.
    private func site(of call: FunctionCallExprSyntax) throws -> String {
        let argument = try #require(call.arguments.last)
        let metatype = argument.expression.trimmedDescription
        try #require(argument.label?.text == "at" && metatype.hasSuffix(".self"))
        return String(metatype.dropLast(".self".count))
    }

    private func marker(_ name: String, in source: String, _ expansion: MarkedExpansion) throws -> EnumDeclSyntax {
        let machine = try #require(MarkedExpansion.model(expansion.name, in: source).memberBlock.members
            .compactMap { $0.decl.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let matches = machine.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }.filter { $0.name.text == name }
        try #require(matches.count == 1, "\(name)")
        return matches[0]
    }

    private func replacingMarker(
        _ name: String, with declaration: String, in source: String, _ expansion: MarkedExpansion
    ) throws -> String {
        try replacing(marker(name, in: source, expansion), with: declaration, in: source)
    }

    /// Swift rejects the mutant because of the marker, and the structural check rejects it independently.
    private func expectRejection(_ mutant: String, _ expansion: MarkedExpansion, diagnostic: String) throws {
        let baseline = try compileExpansion(expansion.source)
        try #require(baseline.status == 0, "\(baseline.output)")
        let rejected = try compileExpansion(mutant)
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("error:") && rejected.output.contains(diagnostic), "\(rejected.output)")
        #expect(throws: SourceParseDiagnostic.self) { try expansion.validate(mutant) }
    }

    /// Without the marker, Swift accepts both the original and the mutant.
    private func checkMarker(
        _ expansion: MarkedExpansion, mutant: String, diagnostic: String, withoutMarker: (String) throws -> String
    ) throws {
        try expectRejection(mutant, expansion, diagnostic: diagnostic)
        for source in [expansion.source, mutant] {
            let result = try compileExpansion(withoutMarker(source))
            #expect(result.status == 0, "\(result.output)")
        }
    }

    /// The hand-written client accepts the original and stops on the mutant, so the change has an effect on the machine.
    /// The caller has already shown that the mutant compiles.
    private func expectDifferentOutcome(_ mutant: String, client: String, original: String, message: String) throws {
        let expected = try runExternalGeneratedConsumer(files: [("Model.swift", original), ("Client.swift", client)])
        try #require(expected.status == 0 && expected.output.contains(message), "\(expected.output)")
        let changed = try runExternalGeneratedConsumer(files: [("Model.swift", mutant), ("Client.swift", client)])
        #expect(changed.status != 0 && !changed.output.contains(message), "\(changed.output)")
    }
}
