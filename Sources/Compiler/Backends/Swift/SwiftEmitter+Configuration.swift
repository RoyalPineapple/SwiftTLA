import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    var machineParameters: String {
        program.layout.parameters.isEmpty ? "" : "configuration: Configuration"
    }

    var machineArguments: String {
        program.layout.parameters.isEmpty ? "" : "configuration: configuration"
    }

    var machineCaptures: [String] {
        program.layout.parameters.isEmpty ? [] : ["configuration"]
    }

    /// The configuration field `field` is stored as a Swift type other than the one generated code computes with.
    func needsConfigurationProjection(_ field: String) -> Bool {
        guard let authored = model.authoredConfigurationTypes[field],
              let parameter = program.layout.parameters.first(where: { $0.reference.name == field }),
              let type = program.bindingTypes[parameter.binder] else { return false }
        if case .builder = authored { return false }
        return authored != computedSwiftType(type)
    }

    var projectsConfiguration: Bool {
        program.layout.parameters.contains { needsConfigurationProjection($0.reference.name) }
    }

    func nativeConfigurationValue(_ value: String, field: String, type: CompiledValueType) throws -> String {
        guard needsConfigurationProjection(field) else { return value }
        return "(try SwiftTLA._nativeCheckedProjection(\(value)) as \(try swiftType(type)))"
    }

    mutating func configurationDeclarations(includeStoredConfiguration: Bool = true) throws -> [DeclSyntax] {
        guard !program.layout.parameters.isEmpty else { return [] }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let parameters = program.layout.parameters
        let isAuthored = model.authoredHeader?.configuration != nil
        let inputs = Dictionary(uniqueKeysWithValues: parameters.map {
            ($0.binder, isAuthored ? "input.`\($0.reference.name)`" : "_parameter\($0.binder.ordinal)")
        })
        let nativeInputs = Dictionary(uniqueKeysWithValues: try parameters.map { parameter in
            (parameter.binder, try nativeConfigurationValue(inputs[parameter.binder]!,
                field: parameter.reference.name, type: program.bindingTypes[parameter.binder]!))
        })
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
        let owner = isAuthored ? "input" : "self"
        let formalParameters = try parameters.map { parameter in
            let name = String(reflecting: parameter.reference.name)
            let type = program.bindingTypes[parameter.binder]!
            let input = try nativeConfigurationValue(owner + ".`" + parameter.reference.name + "`",
                field: parameter.reference.name, type: type)
            let value = try formalValue(input, type: type)
            return ".init(token: SwiftTLA._nativeFormalProjectionToken(validating: \(name))!, value: \(value))"
        }.joined(separator: ",\n")
        var storedConfiguration = includeStoredConfiguration
            ? "public let configuration: Configuration\n"
                + "public var configurationForReport: \(nativeStringType)? { configuration._nativeReportFields }"
            : ""
        // A check of a generic model is bounded by the values of the types it names for the type parameters.
        let typeParameters = program.typeParameters.filter { CompiledValueType.memberIDModel(parameter: $0) == nil }
        if !typeParameters.isEmpty {
            storedConfiguration += "\npublic var typeParameterBounds: [Swift.String: Swift.Int] {\n"
                + "[" + typeParameters.map { "(\(String(reflecting: $0)), SwiftTLA._typeArgumentValueCount(of: \($0).self))" }
                    .joined(separator: ", ") + "].reduce(into: [:]) { bounds, entry in bounds[entry.0] = entry.1 }\n}"
        }
        var body: [String] = []
        for parameter in parameters where !isAuthored || model.constrainedConfigurationFields.contains(parameter.reference.name) {
            let value = inputs[parameter.binder]!
            // A parameter without a domain is only given: the initializer stores it unchecked.
            guard let domain = program.behavior.parameterDomains[parameter.binder] else {
                if !isAuthored { body.append("self.`\(parameter.reference.name)` = \(value)") }
                continue
            }
            let membership = IRExpr(operation: .in, resultType: .bool, children: [
                IRExpr(operation: .boundValue(parameter.binder),
                    resultType: program.bindingTypes[parameter.binder]!, children: []),
                domain
            ])
            body.append("""
            guard \(try expression(membership, state: "", substitutions: nativeInputs)) else {
                throw GeneratedMachineStateDiagnostic.typeMismatch(
                    path: \(String(reflecting: "configuration." + parameter.reference.name)),
                    expected: "a member of the declared parameter domain", actual: \(nativeStringType)(describing: \(value)))
            }
            """)
            if !isAuthored { body.append("self.`\(parameter.reference.name)` = \(value)") }
        }
        if isAuthored {
            let validator = body.isEmpty ? "" : """
            fileprivate static func _validateConfiguration(_ input: Configuration) throws {
                \(body.joined(separator: "\n"))
            }
            """
            return try fragments.declarations("""
            \(validator)
            fileprivate static var _configurationIdentity: String { \(String(reflecting: program.identity.value)) }
            fileprivate static var _configurationFields: [PartialKeyPath<Configuration>: GeneratedModelFieldIdentity] {
                [\(formalNames)]
            }
            fileprivate static func _projectConfiguration(_ input: Configuration) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(formalParameters)])
            }
            \(storedConfiguration)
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
