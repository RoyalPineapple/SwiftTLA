import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
@testable import SwiftTLA
import SwiftTLACompiler
import SwiftTLAModelExpansion
import Testing

struct LinkedLibraryGeneratedDigestTests {
    private struct Host<Library: TLALinked>: ModelExpansion {
        static var linked: [any TLALinked.Type] { TLAStandardLibrary.linked + [Library.self] }
    }

    private struct HostWithUnusedLibrary<Library: TLALinked>: ModelExpansion {
        static var linked: [any TLALinked.Type] { TLAStandardLibrary.linked + [SwiftTLA.AdmissionRules.self, Library.self] }
    }

    private struct TransitiveHost<Reply: TLALinked>: ModelExpansion {
        static var linked: [any TLALinked.Type] { TLAStandardLibrary.linked + [ForwardingAdmissionRules.self, Reply.self] }
    }

    private enum UnusedLibrary: TLALinked {
        static var tlaSwiftName: String { "UnusedLibrary" }
        static var tlaLinkage: TLALinkage {
            .librarySource("enum UnusedLibrary { static func flag() -> Bool { false } }")
        }
    }

    private enum ChangedUnusedLibrary: TLALinked {
        static var tlaSwiftName: String { UnusedLibrary.tlaSwiftName }
        static var tlaLinkage: TLALinkage {
            .librarySource("enum UnusedLibrary { static func flag() -> Bool { true } }")
        }
    }

    private enum ChangedAdmissionRules: TLALinked {
        static var tlaSwiftName: String { SwiftTLA.AdmissionRules.tlaSwiftName }
        static var tlaLinkage: TLALinkage {
            replacingAdmissionResult(with: "operationMatches || recipientMatches")
        }
    }

    private enum ForwardingAdmissionRules: TLALinked {
        static var tlaSwiftName: String { SwiftTLA.AdmissionRules.tlaSwiftName }
        static var tlaLinkage: TLALinkage {
            replacingAdmissionResult(with: "CallSlotReplyRule.accepts(operationMatches: operationMatches, recipientMatches: recipientMatches)")
        }
    }

    private enum ReplyRule: TLALinked {
        static var tlaSwiftName: String { "CallSlotReplyRule" }
        static var tlaLinkage: TLALinkage {
            .librarySource("""
                enum CallSlotReplyRule {
                    static func accepts(operationMatches: Bool, recipientMatches: Bool) -> Bool {
                        operationMatches && recipientMatches
                    }
                }
                """)
        }
    }

    private enum ChangedReplyRule: TLALinked {
        static var tlaSwiftName: String { ReplyRule.tlaSwiftName }
        static var tlaLinkage: TLALinkage {
            .librarySource("""
                enum CallSlotReplyRule {
                    static func accepts(operationMatches: Bool, recipientMatches: Bool) -> Bool {
                        operationMatches || recipientMatches
                    }
                }
                """)
        }
    }

    private static func replacingAdmissionResult(with replacement: String) -> TLALinkage {
        let original = SwiftTLA.AdmissionRules.tlaLinkage
        guard case .librarySource(let source) = original else { return original }
        return .librarySource(source.replacingOccurrences(of: "operationMatches && recipientMatches", with: replacement))
    }

    private static func callSlot() throws -> StructDeclSyntax {
        let file = packageRoot().appendingPathComponent("Sources/EngineModels/SelfChecks/CallSlotFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        return try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "CallSlot" })
    }

    private func generatedDigest<Expansion: ModelExpansion>(
        _ host: Expansion.Type, of model: StructDeclSyntax
    ) throws -> String {
        let mark = try #require(model.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try host.expansion(of: mark, providingMembersOf: model, conformingTo: [], in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics)")
        return try generatedSwiftDigest(in: members)
    }

    @Test func changingAdmissionRulesChangesOnlyTheDependentDigest() throws {
        let model = try Self.callSlot()
        let original = try generatedDigest(Host<SwiftTLA.AdmissionRules>.self, of: model)
        let changed = try generatedDigest(Host<ChangedAdmissionRules>.self, of: model)
        let withUnused = try generatedDigest(HostWithUnusedLibrary<UnusedLibrary>.self, of: model)
        #expect(original != changed)
        #expect(original == withUnused)
    }

    @Test func changingALibraryReadOnlyByAnInvariantChangesTheDigest() throws {
        let source = Parser.parse(source: """
            @TLAModel struct ClaimOnlyLibrary {
                private(set) var ready = false
                @Action mutating func prepare() { ready = true }
                @Invariant var consistent: Bool {
                    AdmissionRules.acceptsReply(operationMatches: true, recipientMatches: ready) == ready
                }
            }
            """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let original = try generatedDigest(Host<SwiftTLA.AdmissionRules>.self, of: model)
        let changed = try generatedDigest(Host<ChangedAdmissionRules>.self, of: model)
        let unused = try generatedDigest(HostWithUnusedLibrary<UnusedLibrary>.self, of: model)
        let changedUnused = try generatedDigest(HostWithUnusedLibrary<ChangedUnusedLibrary>.self, of: model)
        #expect(original != changed)
        #expect(original == unused)
        #expect(unused == changedUnused)
    }

    @Test func changingTheTransitiveReplyRuleChangesTheDependentDigest() throws {
        let model = try Self.callSlot()
        let original = try generatedDigest(TransitiveHost<ReplyRule>.self, of: model)
        let changed = try generatedDigest(TransitiveHost<ChangedReplyRule>.self, of: model)
        #expect(original != changed)
    }
}
