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

    /// The members the author's `Configuration` (declared by `@TLAModel` from the model's settings) calls: its identity,
    /// its formal names, its projection and the `@In` check of its fields.
    mutating func configurationDeclarations(includeStoredConfiguration: Bool = true) throws -> [DeclSyntax] {
        guard hasSettings else { return [] }
        guard model.authoredHeader?.configuration != nil else {
            throw unsupported("settings without the Configuration that @TLAModel declares from the model's own settings")
        }
        // Each setting keeps the author's Swift name and is exported under its checked formal name.
        let settings = zip(checkedSettings, model.formalNames.settings).map {
            (name: $0.name.unescapedSwift, setting: $0, formal: $1.text)
        }
        let formalNames = settings.map { name, _, formal in
            "\\Configuration.`\(name)`: .init(swiftName: \(String(reflecting: name)), formalName: \(String(reflecting: formal)))"
        }.joined(separator: ",\n")
        // Each setting is written from the author's stored value by its checked type.
        // Its token is the setting's exported name.
        let projection = settings.map { name, setting, formal in
            "try sink.field(SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: formal)))!, "
                + "input.`\(name)`, \(formalWrite(setting.type)))"
        }.joined(separator: "\n")
        // A setting with an `@In(values)` domain is checked by the author's own expression, in the static test the macro
        // writes beside it, so the initializer that runs that test throws.
        let validated = settings.filter { $0.setting.domain != nil }.map(\.name)
        let arguments = settings.map { "\($0.name): self.`\($0.name)`" }.joined(separator: ", ")
        let storedConfiguration = includeStoredConfiguration ? """
            public var configuration: Configuration { \(validated.isEmpty ? "" : "try! ")Configuration(\(arguments)) }
            public var configurationForReport: \(nativeStringType)? { configuration._nativeReportFields }
            """ : ""
        let body = validated.map { name in
            let value = "input.`\(name)`"
            return """
            guard Self.\(StructModelSyntax.settingDomainFunctionName(name))(contains: \(value)) else {
                throw GeneratedMachineStateDiagnostic.typeMismatch(
                    path: \(String(reflecting: "configuration." + name)),
                    expected: "a member of the declared parameter domain", actual: \(nativeStringType)(describing: \(value)))
            }
            """
        }
        let validator = body.isEmpty ? "" : """
        fileprivate static func _validateConfiguration(_ input: Configuration) throws {
            \(body.joined(separator: "\n"))
        }
        """
        return try nativeDeclarations("""
        \(validator)
        fileprivate static var _configurationIdentity: String { \(String(reflecting: model.identity.value)) }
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
