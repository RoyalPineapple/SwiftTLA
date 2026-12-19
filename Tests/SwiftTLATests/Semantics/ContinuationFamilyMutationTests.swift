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
}
