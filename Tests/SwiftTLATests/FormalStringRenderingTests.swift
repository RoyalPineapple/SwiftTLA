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

        let text = Var<String>("text")
        let note = Var<String>("note")
        let specification = TLASpec("EscapedStrings") {
            Variable(text, "e\u{301}")
            Variable(note, "\\* SwiftTLA formal strings: utf8-v1")
        }
        let rendered = try specification.compile().productExport().tlaBundle.tla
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
