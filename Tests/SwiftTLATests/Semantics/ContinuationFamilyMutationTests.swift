import Foundation
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLAModelExpansion
import Testing
import TLAPlusParser
import struct TLAPlusSyntax.OperatorDeclSyntax
import UpstreamParity
@testable import SwiftTLACompiler

struct ContinuationFamilyMutationTests {
    private typealias Family = ContinuationFamilyFixtures
    private typealias Oracle = ContinuationFamilyExpectations

    @Test("The same wrong continuation in public send and native checking still fails the authored comparison")
    func wrongNativeContinuation() throws {
        let input = try seedCase()
        let source = try expanded(input)
        let baseline = try ContinuationFamilyProbe.nativeRows([input], overridingSources: [input.id: source])
        let authored = ContinuationFamilyProbe.expectedRows(input)
        try #require(baseline == authored, "\(input.id) seed \(Family.seed): \(baseline)")

        let compiled = try ModelSourceCompiler.parseAndVerify(modelDeclaration(input.source, named: input.modelName))
        let generatedModel = try modelDeclaration(source, named: input.modelName)
        let machine = try #require(generatedModel.memberBlock.members
            .compactMap { $0.decl.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let accept = try #require(compiled.program.behavior.actions.first { $0.declaration.name == "accept" }).id.ordinal
        let finish = try #require(compiled.program.layout.controlLocations.first { $0.sourceName == "finish" }).id.ordinal
        let done = try #require(compiled.program.layout.controlLocations.first { $0.sourceName == "Done" }).id.ordinal
        let body = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_step\(accept)" || $0.name.text == "_visitUpdates\(accept)" })
        let stores = LocationReferences(location: finish)
        stores.walk(body)
        try #require(stores.matches.count == 1, "Expected one finish operand inside the physical accept body")
        let mutant = replacing(stores.matches[0], in: source, with: "_ControlLocation.location\(done)")
        let actual = try ContinuationFamilyProbe.nativeRows([input], overridingSources: [input.id: mutant])

        let outcome = Oracle.expected(input)
        let step = try #require(outcome.edges.firstIndex { $0.action == "accept" })
        let edge = outcome.edges[step]
        let before = row(outcome.states[edge.source])
        let target = outcome.states[edge.target]
        let correct = row(target)
        let wrong = row(target, position: "Done")
        let checked = "\(input.id)|edge|\(before)|accept|"
        let sent = "\(input.id)|public|\(step + 1)|\(before)|accept|"
        let sentRows = actual.filter { $0.hasPrefix("\(input.id)|public|") }
        let expectedSentRows = authored.filter { $0.hasPrefix("\(input.id)|public|") }
        #expect(Array(sentRows.prefix(step)) == Array(expectedSentRows.prefix(step)))
        for earlier in outcome.edges.prefix(step) {
            let start = row(outcome.states[earlier.source])
            let arrival = row(outcome.states[earlier.target])
            let prefix = "\(input.id)|edge|\(start)|"
            #expect(actual.filter { $0.hasPrefix(prefix) } == ["\(prefix)\(earlier.action)|\(arrival)"])
        }
        try #require(actual.filter { $0.hasPrefix(checked) } == [checked + wrong])
        try #require(actual.filter { $0.hasPrefix(sent) } == [sent + wrong])
        #expect(authored.contains(checked + correct))
        #expect(authored.contains(sent + correct))
        #expect(!actual.contains(checked + correct) && !actual.contains(sent + correct))
        #expect(!actual.contains { $0.contains("|finish|") })
        print("Semantic probe · continuation-wrong-native · seed=0x1107c011 · accept stored Done instead of finish")
    }

    @Test("Pinned TLC rejects a legal wrong destination in the actual rendered accept action",
          .enabled(if: pinnedTLCIsInstalled))
    func wrongConfiguredContinuation() throws {
        let input = try seedCase()
        let compiled = try CompiledModel(source: input.source, declarationNamed: input.modelName)
        let rendered = try compiled.render()
        let root = try rendered.tlaBundle(checking: [], checkDeadlock: false).root.tla
        let baseline = try ContinuationFamilyProbe.configured(input, rendered: rendered, id: "continuation-preserved")
        try #require(baseline.outcome == .completed, "\(baseline.output)")

        let original = #"pc' = "finish""#
        let mutant = #"pc' = "Done""#
        let action = try #require(rendered.actions.first { $0.sourceName == "accept" && $0.arguments.isEmpty })
        let parsed = TLAPlusParser.Parser.parse(source: root)
        try #require(!parsed.hasError)
        let accept = try #require(parsed.module.units.lazy.compactMap { $0.as(OperatorDeclSyntax.self) }.first {
            guard case .identifier(let signature) = $0.signature else { return false }
            return signature.name.text == action.emittedBaseName
        })
        try #require(accept.body.description.contains(original), "Expected finish assignment inside the actual accept definition")
        try #require(root.components(separatedBy: original).count == 2, "Expected one actual finish assignment to pc")
        let changed = root.replacingOccurrences(of: original, with: mutant)
        let result = try ContinuationFamilyProbe.configured(input, rendered: rendered, rootText: changed,
            id: "continuation-wrong-configured")
        try #require(result.outcome == .safetyViolation, "\(result.output)")
        try #require(result.output.contains("Invariant AuthoredContinuation is violated"), "\(result.output)")
        try #require(result.output.contains(#"pc = "accept""#), "\(result.output)")
        print("Semantic probe · continuation-wrong-configured · seed=0x1107c011 · AuthoredContinuation rejects accept")
    }

    private func seedCase() throws -> Family.Case {
        try #require(Family.cases.first { $0.pendingTurns == 2 && $0.variant == .plain })
    }

    private func row(_ snapshot: Oracle.Snapshot, position: String? = nil) -> String {
        "\(position ?? snapshot.position),\(snapshot.count),\(snapshot.receipt),\(snapshot.finished),\(snapshot.saved)"
    }

    private func expanded(_ input: Family.Case) throws -> String {
        let file = try AuthoredSwiftSource.parse(input.source)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: input.modelName + ".swift")
        ])
        let expansion = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expansion
    }

    private func modelDeclaration(_ source: String, named name: String) throws -> StructDeclSyntax {
        let file = try AuthoredSwiftSource.parse(source)
        return try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name })
    }

    private func replacing(_ node: some SyntaxProtocol, in source: String, with replacement: String) -> String {
        var bytes = Array(source.utf8)
        let range = node.positionAfterSkippingLeadingTrivia.utf8Offset..<node.endPositionBeforeTrailingTrivia.utf8Offset
        bytes.replaceSubrange(range, with: replacement.utf8)
        return String(decoding: bytes, as: UTF8.self)
    }

    private final class LocationReferences: SyntaxVisitor {
        private let location: String
        private(set) var matches: [MemberAccessExprSyntax] = []

        init(location: Int) {
            self.location = "location\(location)"
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
            if node.base?.trimmedDescription == "_ControlLocation", node.declName.baseName.text == location {
                matches.append(node)
            }
            return .visitChildren
        }
    }
}
