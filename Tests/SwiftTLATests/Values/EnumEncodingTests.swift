import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct EnumEncodingTests {
    @Test("mixed formal tags retain nominal identity instead of projecting to a scalar")
    func retainsNominalType() throws {
        let types = try CompiledTypeContext(enums: .init(cases: ["Datum": [
            (name: "model", value: .constant("d1")),
            (name: "text", value: .string("d1_OF_DATUM")),
        ]]), formalNames: [:])
        #expect(types.namedRepresentations["Datum"] == nil)
        #expect(types.canProjectRead(.named("Datum"), to: .named("Datum")))
        #expect(!types.canProjectRead(.named("Datum"), to: .string))
        #expect(!types.canProjectRead(.named("Datum"), to: .modelValue))
        #expect(types.canProjectRead(.finite([.constant("d1")]), to: .named("Datum")))
        #expect(!types.canProjectRead(.finite([.string("d1")]), to: .named("Datum")))
    }
}
