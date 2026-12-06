import SwiftSyntax
import SwiftTLA

extension NativeSwiftEmitter {
    var machineParameters: String {
        program.layout.parameters.isEmpty ? "" : "configuration: Configuration"
    }

    var machineArguments: String {
        program.layout.parameters.isEmpty ? "" : "configuration: configuration"
    }

    var machineCaptures: [String] {
        program.layout.parameters.isEmpty ? [] : ["configuration"]
    }

    mutating func configurationDeclarations(includeStoredConfiguration: Bool = true) throws -> [DeclSyntax] {
        guard !program.layout.parameters.isEmpty else { return [] }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let parameters = program.layout.parameters
        let inputs = Dictionary(uniqueKeysWithValues: parameters.map { ($0.binder, "_parameter\($0.binder.ordinal)") })
        let fields = try parameters.map {
            "public let `\($0.reference.name)`: \(try swiftType(program.bindingTypes[$0.binder]!))"
        }.joined(separator: "\n")
        let arguments = try parameters.map {
            "`\($0.reference.name)` \(inputs[$0.binder]!): \(try swiftType(program.bindingTypes[$0.binder]!))"
        }.joined(separator: ", ")
        let displayNames = parameters.map {
            "\\Configuration.`\($0.reference.name)`: \(String(reflecting: $0.reference.displayLabel ?? $0.reference.name))"
        }.joined(separator: ",\n")
        let formalNames = try parameters.map { parameter in
            guard let formalName = program.binderNames[parameter.binder] else {
                throw unsupported("unresolved configuration parameter: \(parameter.reference.name)")
            }
            return "\\Configuration.`\(parameter.reference.name)`: .init(swiftName: \(String(reflecting: parameter.reference.name)), formalName: \(String(reflecting: formalName)))"
        }.joined(separator: ",\n")
        let isAuthored = model.authoredHeader?.configuration != nil
        let owner = isAuthored ? "input" : "self"
        let formalParameters = try parameters.map { parameter in
            let name = String(reflecting: parameter.reference.name)
            let value = try formalValue(owner + ".`" + parameter.reference.name + "`", type: program.bindingTypes[parameter.binder]!)
            return ".init(token: SwiftTLA._nativeFormalProjectionToken(validating: \(name))!, value: \(value))"
        }.joined(separator: ",\n")
        let storedConfiguration = includeStoredConfiguration ? "public let configuration: Configuration\npublic var configurationForReport: \(nativeStringType)? { configuration._nativeReportFields }" : ""
        if isAuthored {
            return try fragments.declarations("""
            fileprivate static var _configurationIdentity: String { \(String(reflecting: program.identity.value)) }
            fileprivate static var _configurationFields: [PartialKeyPath<Configuration>: GeneratedModelFieldIdentity] {
                [\(formalNames)]
            }
            fileprivate static func _projectConfiguration(_ input: Configuration) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(formalParameters)])
            }
            static func Validation(_ name: String, label: String? = nil, configuration: Configuration) -> SwiftTLA.ValidationDeclaration {
                configuration._validation(name, label: label)
            }
            \(storedConfiguration)
            """)
        }
        var body: [String] = []
        for parameter in parameters {
            guard let domain = program.behavior.parameterDomains[parameter.binder] else {
                throw unsupported("missing parameter domain: \(parameter.reference.name)")
            }
            let value = inputs[parameter.binder]!
            let membership = CompiledExpression(operation: .in, resultType: .bool, children: [
                CompiledExpression(operation: .boundValue(parameter.binder),
                    resultType: program.bindingTypes[parameter.binder]!, children: []),
                domain
            ])
            body.append("""
            guard \(try expression(membership, state: "", substitutions: inputs)) else {
                throw GeneratedMachineStateDiagnostic.typeMismatch(
                    path: \(String(reflecting: "configuration." + parameter.reference.name)),
                    expected: "a member of the declared parameter domain", actual: \(nativeStringType)(describing: \(value)))
            }
            self.`\(parameter.reference.name)` = \(value)
            """)
        }
        var declarations = try fragments.declarations("""
        public struct Configuration: GeneratedModelConfiguration {
            public static var modelCompilationIdentity: \(nativeStringType)? { \(String(reflecting: program.identity.value)) }
            public func formalParameters() throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(formalParameters)])
            }
            \(fields)
            public static var displayNames: [PartialKeyPath<Configuration>: \(nativeStringType)] {
                [\(displayNames)]
            }
            public static var fieldIdentities: [PartialKeyPath<Configuration>: GeneratedModelFieldIdentity] {
                [\(formalNames)]
            }
            public init(\(arguments)) throws {
                \(body.joined(separator: "\n"))
            }
        }
        \(storedConfiguration)
        """)
        try addStructuralIdentity(to: &declarations, fields: parameters.map {
            (name: $0.reference.name, type: program.bindingTypes[$0.binder]!)
        })
        return declarations
    }
}
