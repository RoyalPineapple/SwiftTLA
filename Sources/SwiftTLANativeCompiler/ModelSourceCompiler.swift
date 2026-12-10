import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

// MARK: - Shared parsing and verification

package enum TLASpecVerifier {
    static func isParameterlessRefinementTarget(_ declaration: some DeclGroupSyntax) -> Bool {
        if let model = declaration.as(EnumDeclSyntax.self) {
            return model.attributes.contains {
                guard let attribute = $0.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "TLAModel",
                      let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), let flag = arguments.first,
                      flag.label?.text == "refinementTarget" else { return false }
                return flag.expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
            }
        }
        let parents = declaration.as(StructDeclSyntax.self)?.inheritanceClause?.inheritedTypes
        return parents?.contains { $0.type.trimmedDescription.split(separator: ".").last == "ParameterlessGeneratedModel" } == true
    }

    package static let storedInstanceMessage = "@TLAModel models cannot declare instance stored properties; model state belongs in the static specification"

    package static func storedInstanceBinding(in declaration: some DeclGroupSyntax) -> PatternBindingSyntax? {
        for member in declaration.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
                  let binding = variable.bindings.first(where: isInstanceStoredBinding) else {
                continue
            }
            return binding
        }
        return nil
    }

    private static func isInstanceStoredBinding(_ binding: PatternBindingSyntax) -> Bool {
        guard let accessorBlock = binding.accessorBlock else { return true }
        guard case .accessors(let accessors) = accessorBlock.accessors else { return false }
        return accessors.contains { accessor in
            accessor.accessorSpecifier.text == "willSet" || accessor.accessorSpecifier.text == "didSet"
        }
    }

    package static func parseAndVerify(_ declaration: some DeclGroupSyntax, modules: [String: TLASpec] = [:], armLocation: ((FunctionCallExprSyntax) -> String?)? = nil) throws -> MacroCompilation {
        try verifiedModel(declaration, modules: modules, armLocation: armLocation) { parsed in
            (try parsed.compile(), ())
        }.model
    }

    /// Also returns the specification the syntax parser read and the compilation the model was resolved from.
    package static func parseAndVerifyRetainingSpecification(
        _ declaration: some DeclGroupSyntax, modules: [String: TLASpec] = [:],
        armLocation: ((FunctionCallExprSyntax) -> String?)? = nil
    ) throws -> (model: MacroCompilation, parsed: TLASpec, specification: CompiledSpecification) {
        let verified = try verifiedModel(declaration, modules: modules, armLocation: armLocation) { parsed in
            let specification = try parsed.compile()
            return (specification, (parsed: parsed, specification: specification))
        }
        return (verified.model, verified.evidence.parsed, verified.evidence.specification)
    }

    /// What the syntax parser read from one model declaration, before compilation.
    struct ParsedModel {
        let typeName: String
        let members: MemberBlockItemListSyntax
        let source: ModelSpecificationSyntax.Specification
        let sourceMetadata: SourceTypeMetadata
        let parser: ParserSession
        let specification: TLASpec
        let branchLocations: [Int: String]
    }

    static func parsedModel(_ declaration: some DeclGroupSyntax, modules: [String: TLASpec] = [:], armLocation: ((FunctionCallExprSyntax) -> String?)? = nil) throws -> ParsedModel {
        let typeName: String
        if let model = declaration.as(StructDeclSyntax.self) { typeName = model.name.text }
        else if let model = declaration.as(EnumDeclSyntax.self),
                !model.memberBlock.members.contains(where: { $0.decl.is(EnumCaseDeclSyntax.self) }) {
            typeName = model.name.text
        } else { throw ModelMacroError.invalidHost }
        let memberList = declaration.memberBlock.members

        guard let source = try Self.findSpec(in: memberList, defaultName: typeName) else {
            throw ModelMacroError.missingSpecification(typeName: typeName)
        }

        let sourceMetadata = try SourceDeclarationTypes.metadata(in: memberList, actionNamespace: source.header?.actions)
        let parser = ParserSession(sourceTypes: sourceMetadata, importedModules: modules)
        parser.sourceModelTypeName = typeName
        if let header = source.header {
            if let action = header.actions, !memberList.contains(where: { $0.decl.as(EnumDeclSyntax.self)?.name.text == action }) {
                throw SourceParseDiagnostic(message: "#spec actions must name a nested Swift enum.", source: source.closure)
            }
            if let stateName = header.state {
                guard let state = sourceMetadata.structs[stateName] else {
                    throw SourceParseDiagnostic(message: "#spec state must name a nested Swift struct.", source: source.closure)
                }
                try parser.bindAuthoredState(header, state: state, closure: source.closure)
            } else {
                let names = ModelSpecificationSyntax.parameterNames(in: source.closure)
                guard names.count == 1 else {
                    throw SourceParseDiagnostic(message: "Name the configuration argument.", source: source.closure)
                }
                parser.configurationReceiver = names[0]
            }
            if let name = header.configuration {
                guard let configuration = sourceMetadata.structs[name] else {
                    throw SourceParseDiagnostic(message: "Declare the registered Configuration as a nested struct.", source: source.closure)
                }
                parser.configurationFields = try AuthoredStateField.read(configuration, configuration: true)
                guard !parser.configurationFields.isEmpty else {
                    throw SourceParseDiagnostic(message: "Omit Configuration for a parameterless model.", source: configuration)
                }
            }
        }
        var branchLocations: [Int: String] = [:]
        if let armLocation {
            parser.locateArm = { arm in
                guard let location = armLocation(arm) else { return nil }
                let offset = arm.positionAfterSkippingLeadingTrivia.utf8Offset
                branchLocations[offset] = location
                return offset
            }
        }
        parser.effectBinding = source.effects == nil ? nil : ModelSpecificationSyntax.parameterNames(in: source.closure).last
        var parsed = parser.parseSpecClosure(named: source.name, source.closure)
        parsed.observesTransitionEffects = source.effects != nil
        return ParsedModel(typeName: typeName, members: memberList, source: source, sourceMetadata: sourceMetadata,
            parser: parser, specification: parsed, branchLocations: branchLocations)
    }

    private static func verifiedModel<Evidence>(_ declaration: some DeclGroupSyntax, modules: [String: TLASpec] = [:],
        armLocation: ((FunctionCallExprSyntax) -> String?)?,
        compile: (TLASpec) throws -> (CompiledSpecification, Evidence)) throws -> (model: MacroCompilation, evidence: Evidence) {
        if let pair = try PairedModelSource.read(in: declaration, modules: modules) {
            // A pair is one ordinary model built from its two models and their wires.
            let combined = try pair.machines.combined()
            let (compilation, evidence) = try compile(combined)
            let resolver = SourceTypeResolver(metadata: SourceTypeMetadata(enums: pair.enums))
            let surface = try pair.surface(of: combined)
            return (try MacroCompilation(typeName: pair.machines.name, namespace: true,
                program: try CompiledProgram(inputs: resolver.resolve(in: compilation)),
                payloadLabels: surface.payloadLabels,
                effectsType: surface.hasEffects ? PairedModelSurface.requestsName : nil, pair: surface), evidence)
        }
        let read = try parsedModel(declaration, modules: modules, armLocation: armLocation)
        let typeName = read.typeName, memberList = read.members, source = read.source
        let sourceMetadata = read.sourceMetadata, parser = read.parser, parsed = read.specification
        let branchLocations = read.branchLocations
        let enumInfos = sourceMetadata.enums
        let recordIdentities = sourceMetadata.structs.values
            .filter { SourceDeclarationTypes.inheritedTypeNames(in: $0.inheritanceClause).contains("FormalCollectionElement") }
            .map { SourceTypeResolver.qualifiedName(of: $0) }
        do {
            let (compilation, evidence) = try compile(parsed)
            try OrderedIntSourceSyntaxCheck.verify(source.closure, parsed: parsed, enums: enumInfos,
                sourceTypes: sourceMetadata, authoredState: source.header?.state.flatMap { sourceMetadata.structs[$0] }, header: source.header)
            if parsed.variables.isEmpty && parsed.sourceAlgorithms.isEmpty && parsed.assumptions.isEmpty {
                throw ModelMacroError.emptyState
            }
            let program = try CompiledProgram(inputs: parser.sourceTypeResolver.resolve(in: compilation))
            if let header = source.header, header.state == nil,
               !program.layout.variables.isEmpty || !program.behavior.actions.isEmpty {
                throw SourceParseDiagnostic(message: "Register State for a specification with machine behavior.", source: source.closure)
            }
            var actionNames = parser.authoredActionNames
            if let action = source.header?.actions,
               let labels = enumInfos.first(where: { $0.typeName == action || $0.typeName == action + ".Label" }) {
                // Implicit control steps have no Do site from which to recover their Swift spelling.
                for entry in labels.cases {
                    switch entry.value {
                    case .string(let label), .constant(let label):
                        if actionNames[label] == nil { actionNames[label] = entry.name }
                    default: break
                    }
                }
            }
            var payloadLabels: [String: [String]] = [:]
            if let action = memberList.compactMap({ $0.decl.as(EnumDeclSyntax.self) }).first(where: {
                $0.name.text == source.header?.actions
            }) {
                for member in action.memberBlock.members {
                    guard let cases = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
                    for element in cases.elements {
                        guard let parameters = element.parameterClause?.parameters else { continue }
                        payloadLabels[element.name.sourceIdentifierName] = parameters.map { $0.firstName?.sourceIdentifierName ?? "_" }
                    }
                }
            }
            let authoredRecordStorage = NativeTypeDeclarations.recordsUsingFormalStorage(
                in: sourceMetadata, resolver: parser.sourceTypeResolver, authoredStateTypes: parser.authoredStateFields.map(\.type))
            let projectedConfigurationFields = Set(parser.configurationFields.compactMap { field -> String? in
                guard let syntax = field.annotatedType, let type = parser.configurationParameters[field.name]?.type,
                      NativeTypeDeclarations.configurationNeedsProjection(type, written: syntax, aliases: sourceMetadata.aliases)
                else { return nil }
                return field.name
            })
            let model = try MacroCompilation(
                typeName: typeName, namespace: declaration.is(EnumDeclSyntax.self), program: program, hasPublicActionDeclarations: !parsed.publicActionDeclarations.isEmpty,
                authoredActionNames: actionNames, payloadLabels: payloadLabels,
                constrainedConfigurationFields: Set(parser.configurationFields.filter(\.hasExplicitDomain).map(\.name)),
                projectedConfigurationFields: projectedConfigurationFields,
                sourceSetIdentities: Set(enumInfos.filter(\.ownsSetIdentity).map(\.typeName)).union(recordIdentities),
                authoredStorageRecords: authoredRecordStorage.records,
                authoredSwiftStringFields: authoredRecordStorage.swiftStringFields,
                authoredSwiftSetFields: authoredRecordStorage.swiftSetFields,
                isParameterlessRefinementTarget: isParameterlessRefinementTarget(declaration),
                branchLocations: branchLocations,
                effectsType: source.effects, authoredHeader: source.header, preferredStart: parser.preferredStart,
                publicActionArguments: Dictionary(parsed.publicActionDeclarations.compactMap { declaration in
                    (declaration.declaration as? ParsedPublicAction).map { ($0.reference.name, $0.arguments) }
                }, uniquingKeysWith: { first, _ in first })
            )
            return (model, evidence)
        } catch let diagnostic as CompilationDiagnostic {
            var located = diagnostic
            located.sourceOffset = located.sourceOffset
                ?? parser.stateDeclarationOffset(for: located.path)
                ?? parser.actionDeclarationOffset(for: located.path)
                ?? parser.processDomainOffset(for: located.path)
                ?? parser.propertyDeclarationOffset(for: located.path)
                ?? parser.formalDependencyOffset(for: located.path)
                ?? parser.symmetryDeclarationOffset(for: located.path)
            throw located
        }
    }

    // MARK: - Helpers

    package static func findSpec(in members: MemberBlockItemListSyntax, defaultName: String? = nil) throws -> ModelSpecificationSyntax.Specification? {
        do {
            return try ModelSpecificationSyntax.find(in: members, defaultName: defaultName)
        } catch {
            switch error {
            case .multipleEffectDeclarations: throw ModelMacroError.multipleEffectDeclarations
            case .nonLiteralSpecification: throw ModelMacroError.nonLiteralSpecification
            case .dynamicModuleName: throw ModelMacroError.dynamicModuleName
            }
        }
    }

}

/// Compiler entry point for tooling that holds the authored Swift declaration.
public struct CompiledModel: Sendable {
    private let compilation: MacroCompilation

    /// The specification the syntax parser read from this model's source.
    package let parsedSpecification: TLASpec
    /// The compilation of `parsedSpecification` that `program` was resolved from.
    package let specification: CompiledSpecification

    package var program: CompiledProgram { compilation.program }

    /// How the generated machine runs each action, with the argument checks that build a whole domain.
    package var executionReport: MachineExecutionReport { SwiftNativeCompiler.executionReport(for: compilation) }

    /// The arguments whose check on `send` builds the whole domain before it looks for the value, each written
    /// `action.argument`, in declaration order. Such a check takes time and memory in proportion to the domain.
    /// A model that an application runs with a large configuration should have none.
    public var argumentChecksEnumeratingDomain: [String] {
        executionReport.actions.flatMap { action in
            action.argumentChecksEnumeratingDomain.map { "\(action.name).\($0)" }
        }
    }

    public init<D: DeclGroupSyntax & NamedDeclSyntax>(declaration: D, fileName: String = "<source>", modules: [String: TLASpec] = [:]) throws {
        if TLASpecVerifier.storedInstanceBinding(in: declaration) != nil {
            throw CompiledValueType.diagnostic(declaration.name.text, TLASpecVerifier.storedInstanceMessage)
        }
        let converter = SourceLocationConverter(fileName: fileName, tree: declaration.root)
        let base = declaration.position.utf8Offset
        // Attached macros receive the declaration as a detached syntax root. Synthetic binders use offsets in that root.
        let verified = try TLASpecVerifier.parseAndVerifyRetainingSpecification(declaration.detached, modules: modules) { arm in
            guard let end = arm.rightParen else { return nil }
            let start = converter.location(for: .init(utf8Offset: base + arm.calledExpression.positionAfterSkippingLeadingTrivia.utf8Offset))
            let finish = converter.location(for: .init(utf8Offset: base + end.endPositionBeforeTrailingTrivia.utf8Offset))
            return ".init(file: \(String(reflecting: fileName)), line: \(start.line), column: \(start.column), endLine: \(finish.line), endColumn: \(finish.column))"
        }
        compilation = verified.model
        parsedSpecification = verified.parsed
        specification = verified.specification
    }

    /// Selects one top-level model by its Swift declaration name.
    public init(source: String, declarationNamed name: String, fileName: String = "<source>", modules: [String: TLASpec] = [:]) throws {
        let file = Parser.parse(source: source)
        let matches = file.statements.filter {
            $0.item.as(StructDeclSyntax.self)?.name.text == name || $0.item.as(EnumDeclSyntax.self)?.name.text == name
        }
        guard !file.hasError, matches.count == 1, let declaration = matches.first else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: name,
                expected: "one model declaration in a valid Swift source file",
                actual: "found \(matches.count) matching declarations",
                nextSafeAction: "Supply the model's source and Swift declaration name.")
        }
        if let model = declaration.item.as(EnumDeclSyntax.self) {
            try self.init(declaration: model, fileName: fileName, modules: modules)
        } else if let model = declaration.item.as(StructDeclSyntax.self) {
            try self.init(declaration: model, fileName: fileName, modules: modules)
        } else { throw ModelMacroError.invalidHost }
    }

    public init(contentsOf file: URL, declarationNamed name: String, modules: [String: TLASpec] = [:]) throws {
        try self.init(source: String(contentsOf: file, encoding: .utf8), declarationNamed: name, fileName: file.path, modules: modules)
    }

    /// The same member declarations the attached macro emits from this resolved program.
    public func nativeMembers() throws -> [DeclSyntax] {
        try SwiftNativeCompiler.members(for: compilation)
    }

    fileprivate var machineName: String { compilation.machineTypeName }

    fileprivate func emitsMachine<M>(_ machine: M.Type) -> Bool {
        String(reflecting: machine).hasSuffix("." + compilation.machineTypeName)
    }

    public var refinementTargetNames: [String] {
        compilation.program.generatedRefinements.map(\.targetModelType)
    }

    /// The compiled validation owns its parameter bindings and property selection.
    public func render(validation name: String? = nil,
        linking targets: [CompiledModel] = []) throws -> RenderedSpecification {
        try compilation.program.render(validation: name, refinementTargets: linkedPrograms(targets))
    }

    public func render(validation scenario: any AssumptionValidationScenario) throws -> RenderedSpecification {
        guard scenario.compilationIdentity == compilation.program.identity.value,
              scenario.modelDeclarationName == compilation.typeName else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering, path: scenario.name,
                expected: compilation.typeName, actual: scenario.modelDeclarationName,
                nextSafeAction: "Supply an assumption run from this model declaration.")
        }
        return try compilation.program.render(assumptions: scenario)
    }

    /// Projects the authored typed expectations from the compiled Swift scenario.
    public func render<Scenario: ModelValidationScenario>(validation scenario: Scenario, linking targets: [CompiledModel] = []) throws -> RenderedSpecification {
        guard scenario.compilationIdentity == compilation.program.identity.value,
              emitsMachine(Scenario.Machine.self) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering, path: scenario.name,
                expected: compilation.typeName, actual: String(describing: Scenario.Machine.self),
                nextSafeAction: "Supply a scenario generated from the same model declaration.")
        }
        if let parameters = try scenario.externalRunParameters() {
            return try compilation.program.render(external: scenario, parameters: parameters, refinementTargets: linkedPrograms(targets))
        }
        return try compilation.program.render(validation: scenario.name, publicActions: scenario.formalInteractions(),
            refinementTargets: linkedPrograms(targets))
    }

    public func render<Configuration: GeneratedModelConfiguration>(configuration: Configuration, linking targets: [CompiledModel] = []) throws -> RenderedSpecification {
        let owner = Configuration.modelCompilationIdentity
        guard owner == compilation.program.identity.value ||
                (Configuration.self == EmptyModelConfiguration.self && compilation.program.layout.parameters.isEmpty) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering, path: "configuration",
                expected: compilation.program.identity.value, actual: owner ?? "unconfigured",
                nextSafeAction: "Supply a configuration generated by the same model declaration.")
        }
        return try render(configuration: configuration.formalParameters(), linking: targets)
    }

    /// Renders the default checks with explicit parameter values keyed by their Swift declaration names.
    public func render(configuration: TLAStateProjection, linking targets: [CompiledModel] = []) throws -> RenderedSpecification {
        try compilation.program.render(validation: nil, configuration: configuration, refinementTargets: linkedPrograms(targets))
    }

    private func linkedPrograms(_ targets: [CompiledModel]) throws -> [String: (program: CompiledProgram, includesControl: Bool)] {
        var result: [String: (program: CompiledProgram, includesControl: Bool)] = [:]
        for target in targets.map(\.compilation) {
            guard result.updateValue((target.program, target.isParameterlessRefinementTarget), forKey: target.machineTypeName) == nil else {
                throw CompiledValueType.diagnostic("refinements", "duplicate target " + target.typeName)
            }
        }
        return result
    }
}

extension RenderedSpecification {
    /// Links another generated model's compiled TLA at the final export boundary.
    @_documentation(visibility: internal)
    public func addingGeneratedRefinement<Abstract: ConfiguredGeneratedModel>(
        _ name: String, instance: String, of abstract: Abstract.Type,
        compiler: CompiledModel, linking targets: [CompiledModel] = [],
        configuration abstractConfiguration: Abstract.Configuration,
        behavior: ModelBehavior = .specification,
        parameters: [(PartialKeyPath<Abstract.Configuration>, String)],
        state: [(PartialKeyPath<Abstract.RefinementState>, String)]
    ) throws -> Self {
        guard compiler.emitsMachine(abstract) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering, path: name,
                expected: String(describing: abstract), actual: compiler.machineName,
                nextSafeAction: "Supply the source for the referenced abstract model.")
        }
        func substitutions<Root>(
            _ values: [(PartialKeyPath<Root>, String)],
            names: [PartialKeyPath<Root>: GeneratedModelFieldIdentity], kind: String
        ) throws -> [(String, String)] {
            let mapped = try values.map { keyPath, expression in
                guard let target = names[keyPath]?.formalName,
                      !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw CompilationDiagnostic(code: .unknownRefinementMappingTarget, stage: .rendering,
                        path: "refinements.\(name).\(kind)", expected: "a generated target field and resolved expression",
                        actual: "an unknown target or empty expression",
                        nextSafeAction: "Map a generated member of the abstract model.")
                }
                return (target, expression)
            }
            guard mapped.count == names.count, Set(mapped.map { $0.0 }).count == names.count else {
                throw CompilationDiagnostic(code: .incompleteRefinementMapping, stage: .rendering,
                    path: "refinements.\(name).\(kind)", expected: "one mapping for every generated target field",
                    actual: "\(mapped.count) mappings for \(names.count) fields",
                    nextSafeAction: "Map every abstract field exactly once.")
            }
            return mapped
        }
        let stateBindings = try substitutions(state, names: Abstract.RefinementState.fieldIdentities, kind: "state")
        let parameterBindings = try substitutions(parameters, names: Abstract.Configuration.fieldIdentities, kind: "parameters")
        return try linkingGeneratedRefinement(name, instance: instance, target: compiler.render(configuration: abstractConfiguration, linking: targets),
            behavior: behavior, parameters: parameterBindings, state: stateBindings)
    }
}
