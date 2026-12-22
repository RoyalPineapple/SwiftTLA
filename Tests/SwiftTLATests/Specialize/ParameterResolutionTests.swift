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

    @Test("parameter identity survives variable substitution")
    func retainsIdentity() {
        let reference = ParameterReference(name: "limit")
        let parameter = StateExpr.parameter(reference)
        #expect(StateExpr.substituteVariable("limit", .int(99), in: parameter) == .parameter(reference))
        #expect(parameter.freeVariableNames.isEmpty)
        #expect(ParameterReference(name: "limit") != reference)
    }

    /// The configured model `limit >= 0`, written in the formal core so the test holds the parameter's reference.
    private func nonnegative(_ read: ParameterReference) -> TLASpec {
        TLASpec(name: "Configured", variables: [], actions: [],
            invariants: [.init(name: "Nonnegative", body: .greaterOrEqual(.parameter(read), .int(0)))])
    }

    @Test("lowering retains a parameter as a resolved binder rather than a literal")
    func resolvesParameter() throws {
        let reference = ParameterReference(name: "limit")
        var spec = nonnegative(reference)
        spec.parameters = [.init(reference: reference, swiftType: "Int", domain: .setLiteral([.value(.int(0)), .value(.int(1))]))]
        let compilation = try spec.compile()
        let binding = try #require(compilation.layout.parameters.first)
        #expect(binding.reference == reference)
        #expect(binding.swiftType == "Int")
        let lowered = try #require(compilation.semantics.behavior.invariants[0].loweredQuery)
        #expect(lowered.expression.children[0].operation == .boundValue(binding.binder))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        #expect(program.bindingTypes[binding.binder] == .int)
        #expect(program.behavior.parameterDomains[binding.binder]?.resultType == .set(.int))
        let typed = try #require(program.behavior.invariants[0].loweredQuery)
        #expect(typed.expression.children[0].operation == .boundValue(binding.binder))
    }

    @Test("a same-named foreign parameter cannot bind to this model")
    func rejectsForeignParameter() throws {
        var spec = nonnegative(.init(name: "limit"))
        spec.parameters = [.init(reference: .init(name: "limit"), swiftType: "Int", domain: .setLiteral([.value(.int(0))]))]
        #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
    }

    @Test("parameter domains must match the declared type")
    func rejectsIncompatibleDomain() throws {
        var spec = TLASpec(name: "Configured", variables: [], actions: [], invariants: [])
        spec.parameters = [.init(reference: .init(name: "enabled"), swiftType: "Bool", domain: .setLiteral([.value(.int(1))]))]
        let compilation = try spec.compile()
        #expect(throws: CompilationDiagnostic.self) {
            try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        }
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
            let reference = ParameterReference(name: name)
            var spec = TLASpec(name: "ParameterNames", variables: [.init(name: "limit", initial: .int(0))],
                actions: [.init(name: "advance", body: .assign(.named("limit"), .int(1)))], invariants: [])
            spec.parameters = [.init(reference: reference, swiftType: "Int", domain: .integerRange(.int(1), .int(3)))]
            let compilation = try spec.compile()
            let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            let parameter = try #require(program.layout.parameters.first)
            #expect(parameter.reference == reference)
            let formalName = try #require(program.binderNames[parameter.binder])
            #expect((formalName != name) == needsAlias, "Parameter \(name) must retain a distinct formal name only when needed")
            if let expected = ["WF_count": "_WF_count", "SF_count": "_SF_count", "_1": "v_1",
                               "IF": "_IF", "LET": "_LET", "CONSTANTS": "_CONSTANTS",
                               "TRUE": "TRUE_1", "FALSE": "FALSE_1", "BOOLEAN": "BOOLEAN_1", "STRING": "STRING_1"][name] {
                #expect(formalName == expected)
            }
            // Swift cannot declare a property twice. An explicit field spelling
            // creates the same formal collision with the implicit setting name.
            let module = try checkedModel(source: """
                @TLAModel struct ParameterNames {
                    @In(1...3) let \(name): Int
                    @TLAName("limit") private(set) var value = 0
                    @Action mutating func advance() { value = \(name) }
                }
                """, declaration: "ParameterNames").exported()
            #expect(module.tla.contains("VARIABLE limit\n"))
            #expect(module.tla.contains("CONSTANT \(formalName)\n"))
            #expect(module.tla.contains("advance == limit' = \(formalName)"))
            if needsAlias { #expect(!module.tla.contains("CONSTANT \(name)\n")) }
            // The generated configuration of the model's authored struct: its input is the parameter, its state `limit`.
            var surface = GeneratedSurface(typeName: "ParameterNames")
            surface.authoredStruct = GeneratedSurface.AuthoredStruct(actions: ["advance": .init(labels: [])])
            var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: surface))
            let declarations = try emitter.configurationDeclarations()
            let configuration = try #require(declarations.compactMap { $0.as(StructDeclSyntax.self) }
                .first { $0.name.text == "Configuration" })
            let identities = try #require(configuration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
                .first { $0.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "fieldIdentities" } })
            let identityNames = identities.tokens(viewMode: .sourceAccurate).compactMap { token -> String? in
                if case .stringSegment(let value) = token.tokenKind { return value }
                return nil
            }
            #expect(identityNames == [name, formalName])
        }
    }
}
