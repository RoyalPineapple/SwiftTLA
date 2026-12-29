import SwiftTLACheckedModel
import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct FormalStringRenderingTests {
    @Test("typed formal string literals preserve exact token bytes")
    func typedStringLiteralBytes() throws {
        let cases = [
            ("", #""""#),
            ("\"\\\n\r\t\u{c}", #""\"\\\n\r\t\f""#),
            ("\0\u{7}\u{8}\u{b}\u{1b}\u{1f}\u{7f}", #""__SwiftTLA_UTF8_V1__0007080B1B1F7F""#),
            ("e\u{301}\u{2028}🐈", #""__SwiftTLA_UTF8_V1__65CC81E280A8F09F9088""#),
            (FormalStringEncoding.prefix, #""__SwiftTLA_UTF8_V1__5F5F5377696674544C415F555446385F56315F5F""#)
        ]
        for (contents, expected) in cases {
            let expression = try #require(TLAValue.string(contents).expressionSyntax)
            #expect(String(describing: expression).utf8.elementsEqual(expected.utf8))
        }
    }

    @Test("typed string keys keep the exact case expression and its fresh binder")
    func typedStringFunctionBytes() throws {
        let value = TLAValue.function([.string("__tla_fn_0"): .string("\0"), .string("z"): .int(1)])
        let expected = #"[__tla_fn_0_ \in {"__tla_fn_0", "z"} |-> "#
            + #"CASE (__tla_fn_0_ = "__tla_fn_0") -> "__SwiftTLA_UTF8_V1__00" [] (__tla_fn_0_ = "z") -> 1]"#
        let expression = try #require(value.expressionSyntax)
        #expect(String(describing: expression).utf8.elementsEqual(expected.utf8))
    }

    @Test("the formal export preserves both exact Unicode function keys and the selected write")
    func keepsExactUnicodeKeys() throws {
        // A Swift literal enters the model in NFC. Build the two formal inputs
        // directly, so the exact-byte control cannot collapse to one Swift key.
        typealias Literal = SwiftTLACheckedModel.Expr
        let span = SwiftTLACheckedModel.SourceSpan(file: "ExactUnicodeKeys.swift", utf8: 0..<1)
        let composed = Literal.string("é", at: span)
        let decomposed = Literal.string("e\u{301}", at: span)
        let dictionary = try Literal.dictionaryLiteral([(composed, .int(10, at: span)), (decomposed, .int(20, at: span))],
            key: .string, value: .int, at: span)
        let initial = try Literal.apply(.fixedDomain, [dictionary], at: span)
        let values = Literal.field(FieldID(0), initial.type, at: span)
        let write = try Literal.apply(.replacingValue, [values, decomposed, .int(21, at: span)], at: span)
        let reads = try [composed, decomposed].map { try Literal.apply(.dictValue, [values, $0], at: span) }
        let model = try SwiftTLACheckedModel.Model(name: Name("ExactUnicodeKeys"), span: span, constants: [],
            fields: [.init(name: Name("values"), type: initial.type, start: .value(initial), span: span)], locals: [],
            actions: [.init(name: Name("WriteDecomposed"), parameters: [], fairness: .none, body: [.assign(FieldID(0), write, span)], span: span)],
            claims: [.init(name: Name("ReadsBoth"), role: .invariant, condition: .apply(.intLess, reads, at: span), span: span)])
        let tla = try model.exported().tla
        let invariant = try #require(tla.split(separator: "\n").first { $0.hasPrefix("ReadsBoth == ") })
        #expect(invariant.contains(#""__SwiftTLA_UTF8_V1__C3A9""#))
        #expect(invariant.contains(#""__SwiftTLA_UTF8_V1__65CC81""#))
        #expect(tla.contains(#"EXCEPT !["__SwiftTLA_UTF8_V1__65CC81"]"#))
    }

    @Test("authored dictionary keys read into formal storage in NFC")
    func readsAuthoredDictionaryKeysInNFC() throws {
        let composed = "é"
        let decomposed = "e\u{301}"
        let source = [decomposed: 10, "spare": 20]
        #expect(source.keys.contains { $0.utf8.elementsEqual(decomposed.utf8) })
        let stored = try _NativeMachineOperations.formalStringKeyedDictionary(source)
        #expect(stored == [.init(formalString: composed): 10, .init(formalString: "spare"): 20])
        #expect(try _NativeMachineOperations.authoredStringKeyedDictionary(stored) == source)
    }

    @Test("Authored string storage rejects a formal value or key whose bytes it cannot preserve")
    func rejectsLossyAuthoredDictionaryKey() throws {
        let composed = _NativeString(formalString: "é")
        let decomposed = _NativeString(formalString: "e\u{301}")
        #expect(composed != decomposed)
        #expect(_nativeAuthoredStringsEqual(composed.formalString, decomposed.formalString))
        #expect(!_nativeAuthoredStringsEqual(composed.formalString, "e"))
        #expect(try _nativeAuthoredString(composed).utf8.elementsEqual(composed.formalString.utf8))
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: "Swift.String")) {
            try _nativeAuthoredString(decomposed)
        }
        let accepted = try _NativeMachineOperations.authoredStringKeyedDictionary([composed: 10])
        #expect(accepted == ["é": 10])
        #expect(throws: TLAStateProjectionDiagnostic.self) {
            try _NativeMachineOperations.authoredStringKeyedDictionary([decomposed: 10])
        }
    }

    @Test("TLA string literals escape ASCII syntax and encode Unicode reversibly")
    func escapedLiterals() throws {
        let ascii = "quote\" slash\\ newline\n return\r tab\t form\u{c}"
        let escapedASCII = #""quote\" slash\\ newline\n return\r tab\t form\f""#
        #expect(TLAValue.string(ascii).description == escapedASCII)
        let encodedUnicode = #""__SwiftTLA_UTF8_V1__C3A9""#
        #expect(TLAValue.string("é").description == encodedUnicode)
        #expect(TLAValue.string("e\u{301}").description == #""__SwiftTLA_UTF8_V1__65CC81""#)
        #expect(TLAValue.tuple([.string("é")]).description == "<<\(encodedUnicode)>>")
        #expect(TLAValue.function([.string("é"): .string("é")]).description
            == "[__tla_fn_0 \\in {\(encodedUnicode)} |-> \(encodedUnicode)]")

        // A Swift string enters the model in NFC, as `canonicalSwiftString` gives it.
        let rendered = try checkedModel(source: #"""
            @TLAModel struct EscapedStrings {
                private(set) var text = "e\u{301}"
                private(set) var note = "\\* SwiftTLA formal strings: utf8-v1"
            }
            """#, declaration: "EscapedStrings").exported().tla
        #expect(rendered.contains("text = \(encodedUnicode)"))
        #expect(!rendered.contains("é"))
        #expect(rendered.split(separator: "\n").dropFirst().first == Substring(FormalStringEncoding.declaration))
    }

    @Test("formal string encoding preserves exact bytes and cannot alias an ASCII marker")
    func encodedStringRoundTrips() throws {
        let samples = ["plain", "é", "e\u{301}", "🐈", FormalStringEncoding.prefix,
            FormalStringEncoding.prefix + "C3A9"]
        for sample in samples {
            let encoded = FormalStringEncoding.encode(sample)
            #expect(encoded.utf8.allSatisfy { $0 < 128 })
            #expect(FormalStringEncoding.decode(encoded)?.utf8.elementsEqual(sample.utf8) == true)
        }
        for byte in [0, 1, 11, 27, 31, 127] {
            let value = String(try #require(UnicodeScalar(byte)))
            let encoded = FormalStringEncoding.encode(value)
            #expect(encoded.utf8.starts(with: FormalStringEncoding.prefix.utf8))
            #expect(FormalStringEncoding.decode(encoded)?.utf8.elementsEqual(value.utf8) == true)
            // A raw legacy export still decodes without an encoded marker.
            #expect(FormalStringEncoding.decode(value)?.utf8.elementsEqual(value.utf8) == true)
        }
        #expect(FormalStringEncoding.encode("é") != FormalStringEncoding.encode("e\u{301}"))
        #expect(FormalStringEncoding.decode(FormalStringEncoding.prefix + "C3A") == nil)
        #expect(FormalStringEncoding.decode(FormalStringEncoding.prefix + "C3A9ff") == nil)
        #expect(FormalStringEncoding.decode(FormalStringEncoding.prefix + "c3a9") == nil)

        func standardHex(_ value: String) -> String {
            FormalStringEncoding.prefix + value.utf8.map { byte in
                let digits = String(byte, radix: 16, uppercase: true)
                return digits.count == 1 ? "0" + digits : digits
            }.joined()
        }
        for scalar in Array(0...127) + Array(0x80...0xBF) + [0x7FF, 0x800, 0x10FFFF] {
            let value = FormalStringEncoding.prefix + String(try #require(UnicodeScalar(scalar)))
            #expect(FormalStringEncoding.encode(value) == standardHex(value))
        }
    }

    @Test("typed Swift strings have one formal value for canonical equivalents")
    func typedStringIdentity() throws {
        let composed = "\u{00E9}"
        let decomposed = "e\u{301}"
        #expect(Set([FormalString(formalString: composed), FormalString(formalString: decomposed)]).count == 2)
        #expect(FormalString(sourceString: decomposed) == FormalString(formalString: composed))
        #expect(composed == decomposed)
        #expect(composed.tlaValue == decomposed.tlaValue)
        #expect(Set([composed.tlaValue, decomposed.tlaValue]).count == 1)
        guard case .string(let encoded) = decomposed.tlaValue else {
            Issue.record("Expected a formal string")
            return
        }
        #expect(encoded.utf8.elementsEqual(composed.utf8))
        let decodedRawFormal = try #require(String(formalValue: .string(decomposed)))
        #expect(decodedRawFormal.utf8.elementsEqual(composed.utf8))
    }
}
