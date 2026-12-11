import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// What the generated Swift takes from the model's Swift source beyond its compiled program: Swift spellings and
/// storage choices, the registered header, the preferred start and the arm location table.
///
/// It is computed from the parse in one place (`TLASpecVerifier.surface`); nothing is read from syntax after that.
package struct GeneratedSurface: Sendable {
    package var typeName: String
    /// The model is an enum namespace whose generated machine is the nested `Machine`.
    package var namespace = false
    package var hasPublicActionDeclarations = false
    /// The Swift spelling of each action, keyed by its formal name.
    package var authoredActionNames: [String: String] = [:]
    package var payloadLabels: [String: [String]] = [:]
    package var constrainedConfigurationFields: Set<String> = []
    package var projectedConfigurationFields: Set<String> = []
    package var sourceSetIdentities: Set<String> = []
    package var authoredStorageRecords: Set<CompiledValueType> = []
    package var authoredSwiftStringFields: [CompiledValueType: Set<String>] = [:]
    package var authoredSwiftSetFields: [CompiledValueType: Set<String>] = [:]
    package var isParameterlessRefinementTarget = false
    /// The source location of each choice arm, keyed by the arm's ordinal among the model's arms.
    package var branchLocations: [Int: String] = [:]
    package var effectsType: String?
    package var authoredHeader: SpecTypeHeader?
    package var preferredStart: [(String, CompiledValue, CompiledValueType)]?
    /// The authored arguments of each `Expect`, by name.
    package var publicActionArguments: [String: String] = [:]
    /// Set when the model is a pair of machines. Its generated surface is the pair's, not a single model's.
    package var pair: PairedModelSurface?

    package init(typeName: String) {
        self.typeName = typeName
    }
}

/// The emitter's one input: the compiled program and the surface the parse read from the Swift source.
package final class MacroCompilation: Sendable {
    package let program: CompiledProgram
    package let surface: GeneratedSurface
    let api: GeneratedMachineAPI

    package init(program: CompiledProgram, surface: GeneratedSurface) throws {
        self.program = program
        self.surface = surface
        api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions,
            authoredActionNames: surface.authoredActionNames, payloadLabels: surface.payloadLabels)
    }

    var branchLocations: [Int: String] { surface.branchLocations }
    var supportsPublicActions: Bool {
        hasPublicActionDeclarations || (namespace && authoredHeader?.actions != nil && !api.actions.isEmpty)
    }
    var hasPublicActionDeclarations: Bool { surface.hasPublicActionDeclarations }
    var publicActionArguments: [String: String] { surface.publicActionArguments }
    package var isParameterlessRefinementTarget: Bool { surface.isParameterlessRefinementTarget }
    var authoredStorageRecords: Set<CompiledValueType> { surface.authoredStorageRecords }
    var authoredSwiftStringFields: [CompiledValueType: Set<String>] { surface.authoredSwiftStringFields }
    var authoredSwiftSetFields: [CompiledValueType: Set<String>] { surface.authoredSwiftSetFields }
    var sourceSetIdentities: Set<String> { surface.sourceSetIdentities }
    var constrainedConfigurationFields: Set<String> { surface.constrainedConfigurationFields }
    var projectedConfigurationFields: Set<String> { surface.projectedConfigurationFields }
    var preferredStart: [(String, CompiledValue, CompiledValueType)]? { surface.preferredStart }
    var authoredHeader: SpecTypeHeader? { surface.authoredHeader }
    var effectsType: String? { surface.effectsType }
    var typeName: String { surface.typeName }
    var pair: PairedModelSurface? { surface.pair }
    package var isPair: Bool { pair != nil }
    var namespace: Bool { surface.namespace }
    var machineTypeName: String {
        namespace && !(program.layout.variables.isEmpty && program.behavior.actions.isEmpty) ? typeName + "." + machineName : typeName
    }
    /// A pair's `Machine` is the machine the application runs. The checked machine has its own name.
    var machineName: String { pair == nil ? "Machine" : PairedModelSurface.interleavingName }
    package func containsSourceNominal(_ type: CompiledValueType) -> Bool {
        var pending = [type]
        while let value = pending.popLast() {
            if case .nominalRecord = value { return true }
            if case .named(let name) = value, program.enums.cases[name] != nil { return true }
            pending.append(contentsOf: value.components)
        }
        return false
    }

    package var authoredStateIdentityFields: [String] {
        api.variables.compactMap { variable in
            guard let type = program.variableTypes[variable.id], containsSourceNominal(type) else { return nil }
            return variable.argumentLabel
        }
    }

    package var authoredConfigurationIdentityFields: [String] {
        program.layout.parameters.compactMap { parameter in
            guard let type = program.bindingTypes[parameter.binder], containsSourceNominal(type) else { return nil }
            return parameter.reference.name
        }
    }

    package var authoredActionIdentityPayloads: [(name: String, positions: [Int])] {
        api.actions.compactMap { action in
            let bindings = zip(program[action.compiledAction].bindings, action.bindings).filter { $0.1.isPublic }
            let positions = bindings.enumerated().compactMap { position, binding -> Int? in
                guard let type = program.bindingTypes[binding.0.binder], containsSourceNominal(type) else { return nil }
                return position
            }
            guard !positions.isEmpty else { return nil }
            return (action.swiftIdentifier.filter { $0 != "`" }, positions)
        }
    }
}

/// Emits Swift through the same resolved-program visitor used by the source macro.
package enum SwiftNativeCompiler {
    package static func artifacts(for compilation: MacroCompilation)
        throws -> (ir: CompiledProgram, tla: RenderedModule, swiftMembers: [DeclSyntax]) {
        let tla = try compilation.program.renderModule()
        return (compilation.program, tla, try members(for: compilation))
    }

    package static func members(for compilation: MacroCompilation) throws -> [DeclSyntax] {
        var emitter = NativeSwiftEmitter(model: compilation)
        if compilation.program.layout.variables.isEmpty && compilation.program.behavior.actions.isEmpty {
            return try emitter.assumptionMembers()
        }
        var members = try emitter.machineMembers()
        if compilation.isParameterlessRefinementTarget { members += try emitter.parameterlessRefinementTarget() }
        var declarations: [DeclSyntax] = []
        if compilation.authoredHeader?.configuration != nil {
            declarations.append("""
                static func Validation(_ name: \(raw: nativeStringType), label: \(raw: nativeStringType)? = nil, configuration: Configuration) -> SwiftTLA.ValidationDeclaration {
                    configuration._validation(name, label: label)
                }
                """)
        }
        guard compilation.namespace else { return members + declarations }
        if let pair = compilation.pair {
            let machine = try StructDeclSyntax("public struct \(raw: compilation.machineName): SwiftTLA.GeneratedModelMachine") {
                for member in members { member }
            }
            return try [DeclSyntax(machine)] + emitter.pairedMembers(pair)
        }
        let owner = compilation.typeName
        var aliases: [DeclSyntax] = []
        if let header = compilation.authoredHeader {
            for name in [header.state, header.actions, header.configuration].compactMap({ $0 }) {
                aliases.append("public typealias \(raw: name) = \(raw: owner).\(raw: name)")
            }
        }
        let header = compilation.authoredHeader
        for (role, registered) in [("State", header?.state), ("Action", header?.actions)] where role != registered {
            declarations.append("public typealias \(raw: role) = \(raw: registered ?? "Machine." + role)")
        }
        if header?.configuration == nil && !compilation.program.layout.parameters.isEmpty {
            declarations.append("public typealias Configuration = Machine.Configuration")
        }
        if let effects = compilation.effectsType {
            declarations.append("public typealias Effects = \(raw: effects).Declaration")
            aliases.append("public typealias Effects = \(raw: owner).Effects")
        }
        let conformance = compilation.isParameterlessRefinementTarget ? "SwiftTLA.ParameterlessGeneratedModel, SwiftTLA.GeneratedModelMachine" :
            (compilation.program.layout.parameters.isEmpty ? "SwiftTLA.GeneratedModelMachine" : "SwiftTLA.ConfiguredGeneratedModel, SwiftTLA.GeneratedModelMachine")
        let machine = try StructDeclSyntax("public struct Machine: \(raw: conformance)") {
            for alias in aliases { alias }
            for member in members { member }
        }
        if compilation.hasPublicActionDeclarations {
            declarations.append("typealias Expect = Machine.Expect")
        }
        return [DeclSyntax(machine)] + declarations
    }
}
