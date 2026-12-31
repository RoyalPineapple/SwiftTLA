import Foundation
import SwiftTLAExport
import SwiftTLACompilerSupport
import SwiftParser
import Testing
import SwiftSyntax
@testable import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ParameterResolutionTests {
    @Test("macro declarations retain names, source locations, and range structure")
    func retainsSourceDeclarations() throws {
        let path = "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift"
        let program = try compiledFixture(ConfiguredCounter.self, in: path).program
        let parameters = program.layout.parameters
        #expect(parameters.map(\.reference.name) == ["limit", "stopAtLimit"])

        let source = try String(contentsOf: testSourceFile(path), encoding: .utf8)
        let file = Parser.parse(source: source)
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "ConfiguredCounter" })
        let bytes = Array(source.utf8)
        for parameter in parameters {
            let reference = parameter.reference
            guard case .utf8Offset(let offset) = reference.sourceSpan.location else {
                Issue.record("Missing the source location of \(reference.name)")
                continue
            }
            let start = declaration.position.utf8Offset + offset
            let end = start + reference.sourceSpan.utf8Length
            try #require(start >= 0 && start < end && end <= bytes.count)
            #expect(String(decoding: bytes[start..<end], as: UTF8.self) == reference.name)
        }
        let limit = try #require(parameters.first)
        #expect(program.behavior.parameterDomains[limit.binder]?.operation == .integerRange)
        #expect(program.bindingTypes[limit.binder] == .int)
        let stop = try #require(parameters.last)
        #expect(program.bindingTypes[stop.binder] == .bool)
        #expect(program.behavior.parameterDomains[stop.binder] == nil)
    }

    @Test("legal parameter domains cannot depend on mutable state")
    func rejectsMutableDomain() throws {
        var spec = TLASpec(name: "MutableDomain", variables: [.init(name: "value", initial: .int(2))],
            actions: [], invariants: [])
        spec.parameters = [.init(reference: .init(name: "limit"), swiftType: "Int",
            domain: .integerRange(.int(0), .variable("value")))]
        let compilation = try spec.compile()
        #expect(throws: CompilationDiagnostic.self) {
            try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
    }

    @Test("an export without parameter values rejects unbound model parameters instead of emitting invalid TLA")
    func rejectsUnboundExport() throws {
        let file = testSourceFile("../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift")
        let model = try checkedModel(source: String(contentsOf: file, encoding: .utf8), declaration: "ConfiguredCounter")
        let template = try model.exported().configuration
        #expect(template.contains("\\* CONSTANT limit = (give a value)"))
        #expect(template.contains("\\* CONSTANT stopAtLimit = (give a value)"))
        let empty = try TLAStateProjection(validating: [])
        #expect(throws: EvidenceFormatError.invalidField(record: "ConfiguredCounter", field: "configuration parameters")) {
            try model.configured(with: empty).exported()
        }
    }

    @Test("An explicit field name displaces only a setting without its own formal name")
    func refusesTwoExplicitNames() throws {
        let model = try checkedModel(source: """
            @TLAModel struct ExplicitNames {
                @TLAName("limit") let bound: Int
                @TLAName("limit") private(set) var count = 0
            }
            """, declaration: "ExplicitNames")
        #expect(throws: ExportDefect.self) { try model.exported() }
    }

    @Test("formal parameter names cannot capture state, library or generated declarations")
    func separatesParameterAndStateNames() throws {
        for (name, needsAlias) in [
            ("ceiling", false), ("limit", true), ("Len", true),
            ("Init", true), ("Next", true), ("Spec", true),
            ("WF_count", true), ("SF_count", true), ("_1", true),
            ("IF", true), ("LET", true), ("CONSTANTS", true),
            ("TRUE", true), ("FALSE", true), ("BOOLEAN", true), ("STRING", true)
        ] {
            // Swift cannot declare a property twice. An explicit field spelling
            // creates the same formal collision with the implicit setting name.
            let module = try checkedModel(source: """
                @TLAModel struct ParameterNames {
                    @In(1...3) let \(name): Int
                    @TLAName("limit") private(set) var value = 0
                    @Action mutating func advance() { value = \(name) }
                }
                """, declaration: "ParameterNames").exported()
            let constants = module.tla.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }
            try #require(constants.count == 1, "\(module.tla)")
            let formalName = String(constants[0].dropFirst("CONSTANT ".count))
            #expect((formalName != name) == needsAlias, "Parameter \(name) must retain a distinct formal name only when needed")
            if let expected = ["WF_count": "_WF_count", "SF_count": "_SF_count", "_1": "v_1",
                               "IF": "_IF", "LET": "_LET", "CONSTANTS": "_CONSTANTS",
                               "TRUE": "TRUE_1", "FALSE": "FALSE_1", "BOOLEAN": "BOOLEAN_1", "STRING": "STRING_1"][name] {
                #expect(formalName == expected)
            }
            #expect(module.tla.contains("VARIABLE limit\n"))
            #expect(module.tla.contains("advance == limit' = \(formalName)"))
        }
    }
}
