import SwiftTLACheckedModel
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
        let source = try String(contentsOf: testSourceFile(path), encoding: .utf8)
        let checked = try checkedModel(source: source, declaration: "ConfiguredCounter", file: path)
        let settings = checked.settings
        #expect(settings.map(\.name.swift) == ["limit", "stopAtLimit"])
        let bytes = Array(source.utf8)
        for setting in settings {
            try #require(setting.span.utf8.upperBound <= bytes.count)
            #expect(String(decoding: bytes[setting.span.utf8], as: UTF8.self).contains(setting.name.swift))
        }
        let limit = try #require(settings.first)
        #expect(limit.type == .int)
        #expect(limit.domain != nil)
        let stop = try #require(settings.last)
        #expect(stop.type == .bool)
        #expect(stop.domain == nil)
    }

    @Test("legal parameter domains cannot depend on mutable state")
    func rejectsMutableDomain() throws {
        let refusals = gateRefusals(source: """
            @TLAModel struct MutableDomain {
                private(set) var value = 2
                @In(0...value) let limit: Int
            }
            """)
        // The gate's message is "A setting's domain reads only constants and earlier settings."
        #expect(!refusals.isEmpty)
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
