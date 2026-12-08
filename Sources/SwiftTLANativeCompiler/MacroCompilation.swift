import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

package final class MacroCompilation: Sendable {
    let branchLocations: [Int: String]
    var supportsPublicActions: Bool {
        hasPublicActionDeclarations || (namespace && authoredHeader?.actions != nil && !api.actions.isEmpty)
    }
    let hasPublicActionDeclarations: Bool
    package let isParameterlessRefinementTarget: Bool
    let authoredStorageRecords: Set<CompiledValueType>
    let authoredSwiftStringFields: [CompiledValueType: Set<String>]
    let authoredSwiftSetFields: [CompiledValueType: Set<String>]
    let sourceSetIdentities: Set<String>
    let constrainedConfigurationFields: Set<String>
    let projectedConfigurationFields: Set<String>
    let preferredStart: [(String, CompiledValue, CompiledValueType)]?
    let authoredHeader: SpecTypeHeader?
    let effectsType: String?
    let typeName: String
    let namespace: Bool
    var machineTypeName: String { namespace && !(program.layout.variables.isEmpty && program.behavior.actions.isEmpty) ? typeName + ".Machine" : typeName }
    let api: GeneratedMachineAPI
    package let program: CompiledProgram
    /// The specification the syntax parser read from the model's source, and its compilation.
    /// Both are nil for a program that was not compiled from model source.
    package let parsedSpecification: TLASpec?
    package let specification: CompiledSpecification?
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

    let orderedActionComparisons: [ActionID: StraightLineAssignmentCheck.CompiledComparison]
    let sequentialAssignmentTargets: [ActionID: [BinderID: VariableID]]
    let directCopySource: DirectCopySource?
    let directCopyLexicalSource: DirectCopyLexicalSource?
    let stackSeedSource: OrderedIntStackSeedSource?
    let procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource]

    package init(typeName: String, namespace: Bool = false, program: CompiledProgram, hasPublicActionDeclarations: Bool = false, authoredActionNames: [String: String] = [:], payloadLabels: [String: [String]] = [:], constrainedConfigurationFields: Set<String> = [],
         projectedConfigurationFields: Set<String> = [],
         sourceSetIdentities: Set<String> = [], authoredStorageRecords: Set<CompiledValueType> = [],
         authoredSwiftStringFields: [CompiledValueType: Set<String>] = [:], authoredSwiftSetFields: [CompiledValueType: Set<String>] = [:],
         isParameterlessRefinementTarget: Bool = false, branchLocations: [Int: String] = [:], effectsType: String? = nil, authoredHeader: SpecTypeHeader? = nil, preferredStart: [(String, CompiledValue, CompiledValueType)]? = nil, directCopySource: DirectCopySource? = nil,
         directCopyLexicalSource: DirectCopyLexicalSource? = nil,
         stackSeedSource: OrderedIntStackSeedSource? = nil,
         procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource] = [],
         sequentialAssignmentTargets: [ActionID: [BinderID: VariableID]] = [:],
         orderedActionComparisons: [ActionID: StraightLineAssignmentCheck.CompiledComparison] = [:],
         parsedSpecification: TLASpec? = nil, specification: CompiledSpecification? = nil) throws {
        self.parsedSpecification = parsedSpecification
        self.specification = specification
        self.authoredStorageRecords = authoredStorageRecords
        self.authoredSwiftStringFields = authoredSwiftStringFields
        self.authoredSwiftSetFields = authoredSwiftSetFields
        self.sourceSetIdentities = sourceSetIdentities
        self.preferredStart = preferredStart
        self.authoredHeader = authoredHeader
        self.effectsType = effectsType
        self.isParameterlessRefinementTarget = isParameterlessRefinementTarget
        self.branchLocations = branchLocations
        self.constrainedConfigurationFields = constrainedConfigurationFields
        self.projectedConfigurationFields = projectedConfigurationFields
        self.hasPublicActionDeclarations = hasPublicActionDeclarations
        self.namespace = namespace
        self.typeName = typeName
        self.program = program
        self.sequentialAssignmentTargets = sequentialAssignmentTargets
        self.orderedActionComparisons = orderedActionComparisons
        self.directCopySource = directCopySource
        self.directCopyLexicalSource = directCopyLexicalSource
        self.stackSeedSource = stackSeedSource
        self.procedureLoopSources = procedureLoopSources
        api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions, authoredActionNames: authoredActionNames, payloadLabels: payloadLabels)
    }
}

/// Emits Swift through the same resolved-program visitor used by the source macro.
package enum SwiftNativeCompiler {
    package static func artifacts(for compilation: MacroCompilation)
        throws -> (ir: CompiledProgram, tla: RenderedModule, swiftMembers: [DeclSyntax]) {
        let tla = try compilation.program.renderModule()
        return (compilation.program, tla, try members(for: compilation))
    }

    package static func members(for compilation: MacroCompilation, sharedTypes: NativeTypeDeclarations? = nil) throws -> [DeclSyntax] {
        var emitter = NativeSwiftEmitter(model: compilation, sharedTypes: sharedTypes)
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
