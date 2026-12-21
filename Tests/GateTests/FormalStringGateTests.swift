import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct FormalStringGateTests {
    private let header = #"\* SwiftTLA formal strings: utf8-v1"#

    private func checked(_ source: String, values: [String: String] = [:]) throws -> Model {
        let result = Gate.check(source: source, file: "Text.swift", values: values)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func thePublishedFormalStringModelUsesTheSameBytesAsItsNativeProjection() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels/StringLiteralModel.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let model = try checked(source)
        let escape = try #require(model.actions.first)
        guard case .assign(_, let value, _) = escape.body.last, case .string(let text) = value.kind else {
            Issue.record("Expected an assignment to text")
            return
        }
        let expected = "quote\" slash\\ newline\n return\r tab\t form\u{c} é"
        #expect(text.utf8.elementsEqual(expected.utf8))
        let tla = try model.exported().tla
        let literal = #""__SwiftTLA_UTF8_V1__71756F74652220736C6173685C206E65776C696E650A2072657475726E0D207461620920666F726D0C20C3A9""#
        #expect(tla.split(separator: "\n").dropFirst().first == Substring(header))
        #expect(tla.contains("text' = " + literal))
        #expect(tla.contains("text = " + literal))
    }

    @Test func swiftEscapesAndRawDelimitersAreReadExactlyOnce() throws {
        let model = try checked(##"""
            @TLAModel struct Quotes {
                private(set) var escaped = "\"\\\n\r\t\u{c}"
                private(set) var raw = #"\n"#
            }
            """##)
        let tla = try model.exported().tla
        #expect(tla.contains(#"escaped = "\"\\\n\r\t\f""#))
        #expect(tla.contains(#"raw = "\\n""#))
        #expect(!tla.contains(header))
    }

    @Test func composedAndDecomposedLiteralsHaveOneIdentity() throws {
        let model = try checked(#"""
            @TLAModel struct Words {
                enum Word: String { case coffee = "cafe\u{301}" }
                private(set) var name: SwiftTLA.FormalString = "café"
                private(set) var choice: Word = .coffee
                @Invariant var matches: Bool { name == "cafe\u{301}" }
            }
            """#)
        let tla = try model.exported().tla
        let encoded = #""__SwiftTLA_UTF8_V1__636166C3A9""#
        #expect(tla.contains("name = " + encoded))
        #expect(tla.contains("choice = " + encoded))
        #expect(tla.contains("matches == name = " + encoded))
        #expect(!tla.contains("63616665CC81"))
    }

    @Test func reservedPrefixesAndControlBytesDoNotCollideWithEncodedStrings() throws {
        let model = try checked(#"""
            @TLAModel struct Reserved {
                private(set) var label = "__SwiftTLA_UTF8_V1__C3A9"
                private(set) var control = "\0"
                private(set) var accent = "é"
            }
            """#)
        let tla = try model.exported().tla
        #expect(tla.contains(#"label = "__SwiftTLA_UTF8_V1__5F5F5377696674544C415F555446385F56315F5F43334139""#))
        #expect(tla.contains(#"control = "__SwiftTLA_UTF8_V1__00""#))
        #expect(tla.contains(#"accent = "__SwiftTLA_UTF8_V1__C3A9""#))
    }

    @Test func aConfigurationCanBeTheOnlyPlaceThatNeedsTheEncoding() throws {
        let model = try checked("""
            @TLAModel struct Greeting {
                let greeting: String
                private(set) var text = ""
                @Action mutating func say() { text = greeting }
            }
            """, values: ["greeting": #""\u{1F63A}""#])
        let exported = try model.exported()
        #expect(exported.tla.contains(header))
        #expect(exported.configuration.contains(#"CONSTANT greeting = "__SwiftTLA_UTF8_V1__F09F98BA""#))
    }
}
