import SwiftParser
import SwiftSyntax
import Testing
import SwiftTLACompiler

struct GeneratedSwiftDigestTests {
    private static func digest(
        type: String = "Models.Probe", authored: String = "struct Probe { var value = 0 }",
        generated: [String] = ["func advance() { value += 1 }"], dependencies: [String: String] = [:]
    ) throws -> String {
        let declaration = try #require(Parser.parse(source: authored).statements.first?.item.as(StructDeclSyntax.self))
        let members = try generated.map { source in
            try #require(Parser.parse(source: source).statements.first?.item.as(DeclSyntax.self))
        }
        return GeneratedSwiftDigest.hash(type: type, declaration: declaration, members: members, dependencies: dependencies)
    }

    @Test func deterministicWithOrdinaryTriviaAndDependencyOrdering() throws {
        let first = try Self.digest(dependencies: ["Helper": "abc", "Runtime": "def"])
        let second = try Self.digest(
            authored: "// A model\nstruct Probe {\n    var value = 0 // default\n}",
            generated: ["func advance () {\n    value += 1 // effect\n}"], dependencies: ["Runtime": "def", "Helper": "abc"])
        #expect(first == second)
        #expect(first.count == 64)
        #expect(first.allSatisfy { "0123456789abcdef".contains($0) })
    }

    @Test func changesToExecutableInputsChangeDigest() throws {
        let first = try Self.digest(dependencies: ["Helper": "abc"])
        #expect(try Self.digest(type: "Other.Probe", dependencies: ["Helper": "abc"]) != first)
        #expect(try Self.digest(authored: "struct Probe { var value = 1 }", dependencies: ["Helper": "abc"]) != first)
        #expect(try Self.digest(generated: ["func advance() { value += 2 }"], dependencies: ["Helper": "abc"]) != first)
        #expect(try Self.digest(dependencies: ["Helper": "abd"]) != first)
        #expect(try Self.digest(dependencies: ["OtherHelper": "abc"]) != first)
        #expect(try Self.digest() != first)
        #expect(try Self.digest(generated: [], dependencies: ["Helper": "abc"]) != first)
    }

    @Test func memberOrderAndEncodedBoundariesRemainDistinct() throws {
        let members = ["func one() { value += 1 }", "func two() { value += 2 }"]
        #expect(try Self.digest(generated: members) != Self.digest(generated: Array(members.reversed())))
        #expect(try Self.digest(dependencies: ["αβ": "γ"]) != Self.digest(dependencies: ["α": "βγ"]))
        #expect(try Self.digest(authored: "struct Probe { var value = 1 + 23 }")
            != Self.digest(authored: "struct Probe { var value = 12 + 3 }"))
        #expect(try Self.digest(generated: ["static let path = \"/first/Probe.swift\""])
            != Self.digest(generated: ["static let path = \"/second/Probe.swift\""]))
    }
}
