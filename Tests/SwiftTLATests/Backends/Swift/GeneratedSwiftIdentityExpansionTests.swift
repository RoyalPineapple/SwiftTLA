import Foundation
import SwiftParser
import SwiftSyntax
import Testing

struct GeneratedSwiftIdentityExpansionTests {
    private static let leaf = """
        @TLAModel struct DigestLeaf {
            private(set) var available = true

            @Action mutating func reserve() throws -> Bool {
                let accepted = available
                if try #oneOf([true, false]) {
                    available = false
                } else {
                    available = true
                }
                return accepted
            }
        }
        """

    private static func expanded(_ source: String) throws -> (digest: String, machineTokens: [String]) {
        let output = GeneratorDriverAgreementTests.expand(Parser.parse(source: source), uniqueNamePrefix: "digest_")
        let model = try #require(Parser.parse(source: output).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "DigestLeaf" })
        let members = model.memberBlock.members
        let digest = try generatedSwiftDigest(in: members.map(\.decl))
        let locations = try #require(members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .first { $0.bindings.first?.pattern.trimmedDescription == "_actionLocations" })
        #expect(locations.description.contains(".init(file: \"\(GeneratorDriverAgreementTests.absolutePath)\", line: "))
        return (digest, GeneratorDriverAgreementTests.tokens(locations))
    }

    @Test func unrelatedSourceOffsetsDoNotChangeTheLeafDigest() throws {
        let original = try Self.expanded(Self.leaf)
        #expect(original.digest.count == 64)
        let unrelated = """
            // Unrelated model above the leaf.
            @TLAModel struct Unrelated {
                private(set) var count = 0
                @Action mutating func advance() { count += 1 }
            }

            // Moving the leaf must keep its source diagnostics correct.

            """
        let moved = try Self.expanded(unrelated + "\n" + Self.leaf)
        // The generated machine still records its actual diagnostic locations.
        try #require(original.machineTokens != moved.machineTokens)
        #expect(original.digest == moved.digest)

        let changed = Self.leaf.replacingOccurrences(of: "return accepted", with: "return !accepted")
        try #require(changed != Self.leaf)
        let mutated = try Self.expanded(unrelated + "\n" + changed)
        #expect(mutated.digest != moved.digest)
    }
}
