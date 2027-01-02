import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    var machineParameters: String {
        !hasSettings ? "" : "configuration: Configuration"
    }

    var machineArguments: String {
        !hasSettings ? "" : "configuration: configuration"
    }

    var machineCaptures: [String] {
        !hasSettings ? [] : ["configuration"]
    }

    /// The configuration field `field` is stored as a Swift type other than the one a lowered expression computes with.
    /// Only lowered expressions read it: the `@In` check of a setting (`_validateConfiguration`) and a setting read inside
    /// an action domain (NOTES-types.md). The projection and comparison of the configuration read the author's value.
    func needsConfigurationProjection(_ field: String) -> Bool {
        guard let authored = model.authoredConfigurationTypes[field],
              let parameter = program.layout.parameters.first(where: { $0.reference.name == field }),
              let type = program.bindingTypes[parameter.binder] else { return false }
        if case .builder = authored { return false }
        return authored != computedSwiftType(type)
    }

    func nativeConfigurationValue(_ value: String, field: String, type: CompiledValueType) throws -> String {
        guard needsConfigurationProjection(field) else { return value }
        return "(try SwiftTLA._nativeCheckedProjection(\(value)) as \(try swiftType(type)))"
    }

    /// The members the author's `Configuration` (declared by `@TLAModel` from the model's settings) calls: its identity,
    /// its formal names, its projection and the `@In` check of its fields.
    mutating func configurationDeclarations(includeStoredConfiguration: Bool = true) throws -> [DeclSyntax] {
        guard hasSettings else { return [] }
        guard model.authoredHeader?.configuration != nil else {
            throw unsupported("settings without the Configuration that @TLAModel declares from the model's own settings")
        }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let parameters = program.layout.parameters
        let inputs = Dictionary(uniqueKeysWithValues: parameters.map { ($0.binder, "input.`\($0.reference.name)`") })
        let nativeInputs = Dictionary(uniqueKeysWithValues: try parameters.map { parameter in
            (parameter.binder, try nativeConfigurationValue(inputs[parameter.binder]!,
                field: parameter.reference.name, type: program.bindingTypes[parameter.binder]!))
        })
        let formalNames = try parameters.map { parameter in
            let formalName = try model.formalName(of: parameter)
            return "\\Configuration.`\(parameter.reference.name)`: .init(swiftName: \(String(reflecting: parameter.reference.name)), "
                + "formalName: \(String(reflecting: formalName)))"
        }.joined(separator: ",\n")
        // Each setting is written from the author's stored value by its checked type.
        // Its token is the setting's exported name.
        let projection = zip(checkedSettings, model.formalNames.settings).map { setting, formal in
            let name = setting.name.unescapedSwift
            return "try sink.field(SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: formal.text)))!, "
                + "input.`\(name)`, \(formalWrite(setting.type)))"
        }.joined(separator: "\n")
        let settings = parameters.map { "\($0.reference.name): self.`\($0.reference.name)`" }.joined(separator: ", ")
        let storedConfiguration = includeStoredConfiguration ? """
            public var configuration: Configuration { \(model.constrainedConfigurationFields.isEmpty ? "" : "try! ")Configuration(\(settings)) }
            public var configurationForReport: \(nativeStringType)? { configuration._nativeReportFields }
            """ : ""
        var body: [String] = []
        // The lowered `@In` domain of a setting (NOTES-types.md: it should call a domain method the macro declares).
        for parameter in parameters where model.constrainedConfigurationFields.contains(parameter.reference.name) {
            guard let domain = program.behavior.parameterDomains[parameter.binder] else { continue }
            let membership = IRExpr(operation: .in, resultType: .bool, children: [
                IRExpr(operation: .boundValue(parameter.binder),
                    resultType: program.bindingTypes[parameter.binder]!, children: []),
                domain
            ])
            body.append("""
            guard \(try expression(membership, state: "", substitutions: nativeInputs)) else {
                throw GeneratedMachineStateDiagnostic.typeMismatch(
                    path: \(String(reflecting: "configuration." + parameter.reference.name)),
                    expected: "a member of the declared parameter domain", actual: \(nativeStringType)(describing: \(inputs[parameter.binder]!)))
            }
            """)
        }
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
            var sink = SwiftTLA._NativeProjectionCollector()
            try _visitConfiguration(input, into: &sink)
            return try sink.projection()
        }
        fileprivate static func _visitConfiguration<Sink: SwiftTLA._NativeProjectionSink>(
            _ input: Configuration, into sink: inout Sink) throws {
            \(projection)
        }
        \(storedConfiguration)
        """)
    }
}
