import Foundation
import SwiftSyntax
import SwiftTLA
@_exported import SwiftTLAStandardLibraries
import SwiftTLACompilerSupport

// MARK: - Shared parsing and verification

package enum ModelSourceCompiler {
    package static func modelAttribute(in declaration: some DeclGroupSyntax) -> AttributeSyntax? {
        declaration.attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first {
            let name = SourceDeclarationTypes.attributeName($0)
            return name == "TLAModel" || name == "PortModel"
        }
    }

    static func isParameterlessRefinementTarget(_ declaration: some DeclGroupSyntax) -> Bool {
        if declaration.is(EnumDeclSyntax.self) || isStructModel(declaration),
           let attribute = modelAttribute(in: declaration),
           let flag = attribute.arguments?.as(LabeledExprListSyntax.self)?.first(where: { $0.label?.text == "refinementTarget" }) {
            return flag.expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
        }
        let parents = declaration.as(StructDeclSyntax.self)?.inheritanceClause?.inheritedTypes
        return parents?.contains { $0.type.trimmedDescription.split(separator: ".").last == "ParameterlessGeneratedModel" } == true
    }

    /// Identify the authoring form before checking its members so malformed clauses get their own diagnostic.
    package static func isStructModel(_ declaration: some DeclGroupSyntax) -> Bool {
        declaration.as(StructDeclSyntax.self).map(StructModelSyntax.recognizes) == true
    }

    /// The generated declaration names for a struct model, or the registered names from a legacy fixture header.
    package static func modelHeader(in declaration: some DeclGroupSyntax) -> SpecTypeHeader? {
        let name = declaration.asProtocol(NamedDeclSyntax.self)?.name.text
        if let specification = try? ModelSpecificationSyntax.find(in: declaration.memberBlock.members, defaultName: name) {
            return specification.header
        }
        return (try? StructModelSyntax.read(declaration))??.header
    }

    package static func parseAndVerify(
        _ declaration: some DeclGroupSyntax, linked: [any TLALinked.Type] = TLAStandardLibrary.linked,
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        invariantLocation: ((Syntax) -> String?)? = nil
    ) throws -> MacroCompilation {
        try verifiedModel(declaration, linked: LinkedDeclarations(linked), armLocation: armLocation,
            invariantLocation: invariantLocation) { parsed in
            (try Pipeline.lower(parsed), ())
        }.model
    }

    /// Also returns the specification the syntax parser read and the compilation the model was resolved from.
    package static func parseAndVerifyRetainingSpecification(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations = LinkedDeclarations(TLAStandardLibrary.linked),
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        invariantLocation: ((Syntax) -> String?)? = nil
    ) throws -> (model: MacroCompilation, parsed: TLASpec, specification: LoweredModule) {
        let verified = try verifiedModel(declaration, linked: linked, armLocation: armLocation,
            invariantLocation: invariantLocation) { parsed in
            let specification = try Pipeline.lower(parsed)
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
        /// The shared declarations of linked modules that the model's types name: top-level Swift types.
        let sharedTypeNames: Set<String>
        let parsed: ModelParser.ParsedSource
        var specification: TLASpec { parsed.specification }
        var sourceTypeResolver: SourceTypeResolver { SourceTypeResolver(metadata: sourceMetadata) }
    }

    static func parsedModel(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        invariantLocation: ((Syntax) -> String?)? = nil
    ) throws -> ParsedModel {
        let typeName: String
        if let model = declaration.as(StructDeclSyntax.self) { typeName = model.name.text }
        else if let model = declaration.as(EnumDeclSyntax.self),
                !model.memberBlock.members.contains(where: { $0.decl.is(EnumCaseDeclSyntax.self) }) {
            typeName = model.name.text
        } else { throw ModelMacroError.invalidHost }
        let memberList = declaration.memberBlock.members

        let arguments = modelAttribute(in: declaration)?.arguments?.as(LabeledExprListSyntax.self)
        if let named = arguments?.first(where: { $0.label?.text == "named" }) {
            throw SourceParseDiagnostic(message: "Write `@TLAName(\"Name\") @TLAModel` to give the module another TLA+ name.",
                source: named)
        }
        let moduleNames = declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }
            .filter { SourceDeclarationTypes.attributeName($0) == "TLAName" }
        if let model = try StructModelSyntax.read(declaration) {
            let moduleName = try structModuleName(moduleNames, defaultName: typeName)
            return try parsedStructModel(model, moduleName: moduleName, linked: linked, armLocation: armLocation,
                invariantLocation: invariantLocation)
        }
        guard let source = try Self.findSpec(in: memberList, defaultName: typeName) else {
            if declaration.is(StructDeclSyntax.self) {
                throw SourceParseDiagnostic(message: "'\(typeName)' declares no state, actions, process, or assumptions.",
                    source: declaration, expected: "a supported @TLAModel declaration",
                    nextSafeAction: "Declare @Action methods or an @Process method. For an assumption-only model, "
                        + "declare a Boolean @Assumption property.")
            }
            throw ModelMacroError.missingSpecification(typeName: typeName)
        }
        if let effects = arguments?.first(where: { $0.label?.text == "effects" }),
           !effects.expression.is(NilLiteralExprSyntax.self) {
            throw SourceParseDiagnostic(message: "Use effects: on a struct model with independent @Action methods.", source: effects)
        }
        if let name = moduleNames.first {
            throw SourceParseDiagnostic(message: "The legacy fixture supplies its module name in the specification header.",
                source: name)
        }
        try validateActionNamePlacement(in: memberList, registeredAction: source.header?.actions)

        let typeParameters = try ModelTypeParameters.read(declaration)
        let shared = try linked.sharedDeclarations(namedIn: declaration, typeParameters: typeParameters,
            actionNamespace: source.header?.actions)
        let sourceMetadata = try SourceDeclarationTypes.metadata(in: memberList, actionNamespace: source.header?.actions,
            typeParameters: typeParameters, linked: shared)
        var input = ModelParser.ParseInput(name: source.name, closure: source.closure)
        input.modelTypeName = typeName
        input.sourceTypes = sourceMetadata
        input.importedModules = linked.modules
        input.linkedLibrarySources = linked.librarySources
        if let header = source.header {
            if let action = header.actions, !memberList.contains(where: { $0.decl.as(EnumDeclSyntax.self)?.name.text == action }) {
                throw SourceParseDiagnostic(message: "#spec actions must name a nested Swift enum.", source: source.closure)
            }
            if let stateName = header.state {
                guard let state = sourceMetadata.structs[stateName] else {
                    throw SourceParseDiagnostic(message: "#spec state must name a nested Swift struct.", source: source.closure)
                }
                input.authoredState = (header, state)
            } else {
                let names = ModelSpecificationSyntax.parameterNames(in: source.closure)
                guard names.count == 1 else {
                    throw SourceParseDiagnostic(message: "Name the configuration argument.", source: source.closure)
                }
                input.configurationReceiver = names[0]
            }
            if let name = header.configuration {
                guard let configuration = sourceMetadata.structs[name] else {
                    throw SourceParseDiagnostic(message: "Declare the registered Configuration as a nested struct.", source: source.closure)
                }
                input.configuration = configuration
            }
        }
        input.armLocation = armLocation
        input.invariantLocation = invariantLocation
        input.helperFunctions = try ModelHelperFunctions.read(in: memberList, closure: source.closure)
        input.effectBinding = source.effects == nil ? nil : ModelSpecificationSyntax.parameterNames(in: source.closure).last
        input.observesTransitionEffects = source.effects != nil
        return ParsedModel(typeName: typeName, members: memberList, source: source, sourceMetadata: sourceMetadata,
            sharedTypeNames: Set(shared.compactMap { $0.asProtocol(NamedDeclSyntax.self)?.name.text })
                .subtracting(memberList.compactMap { $0.decl.asProtocol(NamedDeclSyntax.self)?.name.text }),
            parsed: try ModelParser.parse(input))
    }

    private static func structAuthoringDiagnostic(at source: some SyntaxProtocol) -> SourceParseDiagnostic {
        SourceParseDiagnostic(message: "The #spec builder is no longer supported.", source: source,
            expected: "a @TLAModel struct",
            nextSafeAction: "Declare state on the struct and use @Action or @Process methods, "
                + "or declare a Boolean @Assumption property for an assumption-only model.")
    }

    private static func modelHostDiagnostic(at source: some DeclGroupSyntax) -> SourceParseDiagnostic {
        if source.is(EnumDeclSyntax.self) { return structAuthoringDiagnostic(at: source) }
        return SourceParseDiagnostic(message: "@TLAModel requires a struct.", source: source,
            expected: "a @TLAModel struct", nextSafeAction: "Declare the model as a struct. Use the generated Machine or Actor to execute it.")
    }

    package static func requireStructAuthoring(_ declaration: some DeclGroupSyntax) throws {
        guard declaration.is(StructDeclSyntax.self) else { throw modelHostDiagnostic(at: declaration) }
        // A model may declare other models inside it. Check nested declarations before any lowering.
        var groups: [any DeclGroupSyntax] = [declaration]
        while let group = groups.popLast() {
            if modelAttribute(in: group) != nil, !group.is(StructDeclSyntax.self) {
                throw modelHostDiagnostic(at: group)
            }
            for member in group.memberBlock.members {
                if let nested = member.decl.asProtocol(DeclGroupSyntax.self) { groups.append(nested) }
                guard let variable = member.decl.as(VariableDeclSyntax.self),
                      variable.modifiers.contains(where: { $0.name.text == "static" }) else { continue }
                for binding in variable.bindings where binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "spec" {
                    let expression = binding.initializer?.value ?? ModelSpecificationSyntax.singleGetterExpression(binding)
                    if let builder = expression?.as(MacroExpansionExprSyntax.self), builder.macroName.text == "spec" {
                        throw structAuthoringDiagnostic(at: builder)
                    }
                }
            }
        }
    }

    /// The module name: the one `@TLAName("Name")` on the struct gives, or else the struct's own name.
    private static func structModuleName(_ attributes: [AttributeSyntax], defaultName: String) throws -> String {
        guard let attribute = attributes.first else { return defaultName }
        guard attributes.count == 1, let arguments = attribute.arguments?.as(LabeledExprListSyntax.self),
              arguments.count == 1, let argument = arguments.first, argument.label == nil,
              let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              TLAModuleSource.syntaxModuleName(name) != nil else {
            throw SourceParseDiagnostic(message: "Give the model one TLA+ module name with one `@TLAName(\"Name\")`: "
                + "a string literal that is a valid TLA+ module name.", source: attribute)
        }
        return name
    }

    /// Reads an authored struct's members and supplies the generated State, Configuration and Action
    /// declarations to the shared source type resolver.
    private static func parsedStructModel(
        _ model: StructModelSyntax, moduleName: String, linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)?, invariantLocation: ((Syntax) -> String?)?
    ) throws -> ParsedModel {
        let declaration = model.model
        let memberList = declaration.memberBlock.members
        let header = model.header
        try validateActionNamePlacement(in: memberList, registeredAction: header.actions)
        let withGenerated = MemberBlockItemListSyntax(Array(memberList)
            + model.generatedDeclarations().map { MemberBlockItemSyntax(decl: $0) })
        let typeParameters = try ModelTypeParameters.read(declaration)
        let shared = try linked.sharedDeclarations(namedIn: declaration, typeParameters: typeParameters,
            actionNamespace: header.actions)
        let sourceMetadata = try SourceDeclarationTypes.metadata(in: withGenerated, actionNamespace: header.actions,
            typeParameters: typeParameters, linked: shared, structOwner: declaration.name.sourceIdentifierName)
        let closure = ClosureExprSyntax(statements: [])
        var input = ModelParser.ParseInput(name: moduleName, closure: closure)
        input.modelTypeName = model.typeName
        input.sourceTypes = sourceMetadata
        input.importedModules = linked.modules
        input.linkedLibrarySources = linked.librarySources
        input.invariantLocation = invariantLocation
        input.structModel = model
        input.armLocation = armLocation
        input.effectBinding = model.effectDeclaration.map { _ in "effects" }
        input.observesTransitionEffects = model.effectDeclaration != nil
        let source: ModelSpecificationSyntax.Specification = (
            name: moduleName, closure: closure, effects: header.effects.map { $0 + "Requests" }, header: header)
        return ParsedModel(typeName: model.typeName, members: withGenerated, source: source,
            sourceMetadata: sourceMetadata,
            sharedTypeNames: Set(shared.compactMap { $0.asProtocol(NamedDeclSyntax.self)?.name.text })
                .subtracting(memberList.compactMap { $0.decl.asProtocol(NamedDeclSyntax.self)?.name.text }),
            parsed: try ModelParser.parse(input))
    }

    private static func validateActionNamePlacement(in members: MemberBlockItemListSyntax, registeredAction: String?) throws {
        for member in members {
            guard let enumeration = member.decl.as(EnumDeclSyntax.self), enumeration.name.text != registeredAction else { continue }
            // A model-value enum's case names its TLC model value.
            if SourceDeclarationTypes.isModelValueEnum(
                SourceDeclarationTypes.inheritedTypeNames(in: enumeration.inheritanceClause)) { continue }
            // A case of an enum with payloads names its tag.
            if enumeration.memberBlock.members.contains(where: {
                $0.decl.as(EnumCaseDeclSyntax.self)?.elements.contains { $0.parameterClause != nil } == true
            }) { continue }
            for entry in enumeration.memberBlock.members {
                guard let declaration = entry.decl.as(EnumCaseDeclSyntax.self),
                      let name = SourceDeclarationTypes.actionNameAttributes(in: declaration).first else { continue }
                throw SourceParseDiagnostic(message: "This enum case does not declare a model action, model value, or payload tag.",
                    source: name, nextSafeAction: "An action is named by its @Action method or awaited turn. "
                        + "Use @TLAName on that method to give it another name.")
            }
        }
    }

    private static func verifiedModel<Evidence>(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)?,
        invariantLocation: ((Syntax) -> String?)?,
        inPlaceSteps: Set<String>? = nil,
        compile: (TLASpec) throws -> (LoweredModule, Evidence)
    ) throws -> (model: MacroCompilation, evidence: Evidence) {
        try AuthoredSwiftSource.requireComplete(declaration)
        try ModelWordSyntax.rejectOldSpellings(in: declaration)
        // Read from the authored source before its `try`s are blanked: they mark where a step can refuse or throw.
        let inPlaceSteps = inPlaceSteps ?? declaration.as(StructDeclSyntax.self).map { InPlaceStepSyntax.methods(of: $0) } ?? []
        if let throwing = ThrowingActionSyntax(declaration) {
            return try verifiedModel(throwing.declaration, linked: linked,
                armLocation: armLocation.map { locate in { locate(throwing.original(of: $0), throwing.original(of: $1)) } },
                invariantLocation: invariantLocation.map { locate in { locate(throwing.original(of: $0)) } },
                inPlaceSteps: inPlaceSteps, compile: compile)
        }
        // A system's members are named through their types, which only Swift resolves. `@TLAModel` composes the members'
        // generated machines at run time; no pass combines a system into one formal model. Its own part is a model of
        // its own: compiling it reports what the own part gets wrong.
        if let wired = try WiredSystemSyntax.read(declaration), let system = declaration.as(StructDeclSyntax.self) {
            if let own = wired.own {
                _ = try verifiedModel(own.view, linked: linked, armLocation: armLocation, invariantLocation: invariantLocation,
                    compile: compile)
            }
            throw SourceParseDiagnostic(message: "A system is checked through its generated machine "
                + "`\(system.name.text).Interleaving`. Compiling a system to one formal model, such as its TLA+ export, "
                + "is not supported yet.", source: system.name)
        }
        let read = try parsedModel(declaration, linked: linked, armLocation: armLocation,
            invariantLocation: invariantLocation)
        let source = read.source, parsed = read.specification
        do {
            let (compilation, evidence) = try compile(parsed)
            if parsed.variables.isEmpty && parsed.sourceAlgorithms.isEmpty && parsed.assumptions.isEmpty {
                throw ModelMacroError.emptyState
            }
            let resolver = read.sourceTypeResolver
            let program = try Pipeline.typedIR(compilation, types: resolver)
            if let header = source.header, header.state == nil,
               !program.layout.variables.isEmpty || !program.behavior.actions.isEmpty {
                throw SourceParseDiagnostic(message: "Register State for a specification with machine behavior.", source: source.closure)
            }
            return (try MacroCompilation(program: program,
                surface: surface(of: read, declaration: declaration, resolver: resolver, inPlaceSteps: inPlaceSteps)), evidence)
        } catch let diagnostic as CompilationDiagnostic {
            var located = diagnostic
            located.sourceOffset = located.sourceOffset ?? read.parsed.declarationLocations.offset(for: located.path)
            throw located
        }
    }

    /// The facts the generated Swift takes from the model's source, all read from the parse.
    private static func surface(
        of read: ParsedModel, declaration: some DeclGroupSyntax, resolver: SourceTypeResolver, inPlaceSteps: Set<String>
    ) -> GeneratedSurface {
        let facts = read.parsed, source = read.source, metadata = read.sourceMetadata, parsed = read.specification
        var surface = GeneratedSurface(typeName: read.typeName)
        surface.namespace = declaration.is(EnumDeclSyntax.self) || isStructModel(declaration)
        surface.hasPublicActionDeclarations = !parsed.publicActionDeclarations.isEmpty
        surface.authoredActionNames = facts.authoredActionNames
        surface.shadowedSwiftCollections = Set(["Set", "Dictionary"].filter { name in
            declaration.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName == name || metadata.typeParameters.contains(name)
                || read.sharedTypeNames.contains(name) || SourceDeclarationTypes.declaresMember(named: name, in: read.members)
        })
        if let action = source.header?.actions,
           let labels = metadata.enums.first(where: { $0.typeName == action || $0.typeName == action + ".Label" }) {
            // Implicit control steps have no authored method from which to recover their Swift spelling.
            for entry in labels.cases {
                switch entry.value {
                case .string(let label), .constant(let label):
                    if surface.authoredActionNames[label] == nil { surface.authoredActionNames[label] = entry.name }
                default: break
                }
            }
        }
        if let action = read.members.compactMap({ $0.decl.as(EnumDeclSyntax.self) }).first(where: {
            $0.name.text == source.header?.actions
        }) {
            for member in action.memberBlock.members {
                guard let cases = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
                for element in cases.elements {
                    surface.authoredActionCases.insert(element.name.sourceIdentifierName)
                    guard let parameters = element.parameterClause?.parameters else { continue }
                    surface.payloadLabels[element.name.sourceIdentifierName] = parameters.map { $0.firstName?.sourceIdentifierName ?? "_" }
                }
            }
        }
        if let authored = try? StructModelSyntax.read(declaration) {
            surface.authoredStruct = authored.generatedMachineFacts
            surface.authoredStruct?.process?.handed = facts.processHandedValues
            surface.authoredStruct?.process?.procedures = facts.processProcedureCalls
            for name in inPlaceSteps { surface.authoredStruct?.actions[name]?.refusesBeforeWriting = true }
        }
        surface.constrainedConfigurationFields = Set(facts.configurationFields.filter(\.hasExplicitDomain).map(\.name))
        for field in facts.configurationFields {
            if let syntax = field.annotatedType, let authored = try? resolver.authoredSwiftType(for: syntax) {
                surface.authoredConfigurationTypes[field.name] = authored
            }
        }
        let recordIdentities = metadata.structs.values
            .filter { SourceDeclarationTypes.inheritedTypeNames(in: $0.inheritanceClause).contains("FormalCollectionElement") }
            .map { SourceTypeResolver.qualifiedName(of: $0) }
        surface.sourceSetIdentities = Set(metadata.enums.filter(\.ownsSetIdentity).map(\.typeName)).union(recordIdentities)
        let customEquality = CustomEqualityFinder.declarations(in: read.members, actionNamespace: source.header?.actions)
        surface.customEqualityTypes = Set(customEquality.enums.flatMap { [CompiledValueType.named($0), .named($0 + "?")] })
        surface.sharedTypeNames = read.sharedTypeNames
        for name in metadata.structs.keys { _ = try? resolver.resolve(name) }
        let sourceIdentities = surface.sourceSetIdentities
        for (type, record) in resolver.authoredRecords {
            surface.authoredRecordFields[type] = record.fields
            guard case .nominalRecord(let name, _) = type else { continue }
            if sourceIdentities.contains(record.declarationName) { surface.sourceSetIdentities.insert(name) }
            if customEquality.records.contains(record.declarationName) {
                surface.customEqualityTypes.insert(type)
            }
        }
        surface.isParameterlessRefinementTarget = isParameterlessRefinementTarget(declaration)
        surface.branchLocations = facts.branchLocations
        surface.invariantLocations = facts.invariantLocations
        surface.effectsType = source.effects
        surface.authoredHeader = source.header
        if isStructModel(declaration) {
            surface.swiftStorageAssumptions = facts.authoredStateFields.map {
                .init(field: $0.field, role: .state)
            } + facts.configurationFields.map { .init(field: $0, role: .configuration) }
            surface.swiftOperationAssumptions = facts.swiftOperationAssumptions
            surface.fieldIdentitySourceActions = facts.fieldIdentitySourceActions
            let names = declaration.memberBlock.members.flatMap { member -> [String] in
                if let name = member.decl.asProtocol(NamedDeclSyntax.self)?.name { return [name.sourceIdentifierName] }
                return member.decl.as(VariableDeclSyntax.self)?.bindings.compactMap {
                    $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
                } ?? []
            }
            while names.contains(where: { $0.hasPrefix(surface.swiftAssumptionPrefix) }) {
                surface.swiftAssumptionPrefix += "_"
            }
        }
        surface.publicActionArguments = Dictionary(parsed.publicActionDeclarations.compactMap { declaration in
            (declaration.declaration as? ParsedPublicAction).map { ($0.reference.name, $0.arguments) }
        }, uniquingKeysWith: { first, _ in first })
        return surface
    }

    // MARK: - Helpers

    /// Expression overloads used to type-check helper calls in legacy builder fixtures, even before lowering.
    package static func helperOverloads(in declaration: some DeclGroupSyntax) -> [DeclSyntax] {
        let members = declaration.memberBlock.members
        let name = declaration.asProtocol(NamedDeclSyntax.self)?.name.text
        guard let source = try? findSpec(in: members, defaultName: name) else { return [] }
        return ModelHelperFunctions.modelExpressionOverloads(in: members, closure: source.closure)
    }

    package static func findSpec(in members: MemberBlockItemListSyntax, defaultName: String?) throws -> ModelSpecificationSyntax.Specification? {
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

/// How generated Swift writes an authored source location: one spelling for every driver.
///
/// The host file supports local lookup. Reports display the independent portable file identity.
package enum AuthoredBranchLocationSpelling {
    package static func literal(file path: String, line: Int, column: Int, endLine: Int, endColumn: Int, fileID: String?) -> String {
        let portable = fileID.map { ", fileID: \(String(reflecting: $0))" } ?? ""
        return ".init(file: \(String(reflecting: path)), line: \(line), column: \(column), endLine: \(endLine), endColumn: \(endColumn)\(portable))"
    }
}

/// Compiler entry point for tooling that holds the authored Swift declaration.
public struct CompiledModel: Sendable {
    private let compilation: MacroCompilation
    private let sourceMachinePath: String
    private let sourceTargetPaths: [String: String]

    /// The specification the syntax parser read from this model's source.
    package let parsedSpecification: TLASpec
    /// The compilation of `parsedSpecification` that `program` was resolved from.
    package let specification: LoweredModule

    package var program: IRProgram { compilation.program }

    /// How the generated machine runs each action, with the argument checks that build a whole domain.
    package var executionReport: MachineExecutionReport { SwiftBackend.executionReport(for: compilation) }

    public init<D: DeclGroupSyntax & NamedDeclSyntax>(
        declaration original: D, fileName: String = "<source>",
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        let declaration = try AuthoredSwiftSource.complete(original)
        try ModelSourceCompiler.requireStructAuthoring(declaration)
        try self.init(complete: declaration, original: original, fileName: fileName, fileID: fileID, linked: linked)
    }

    /// Compiles a declaration whose authoring form the caller has already selected.
    package init<D: DeclGroupSyntax & NamedDeclSyntax>(
        uncheckedDeclaration original: D, fileName: String, fileID: String?, linked: [any TLALinked.Type]
    ) throws {
        let declaration = try AuthoredSwiftSource.complete(original)
        try self.init(complete: declaration, original: original, fileName: fileName, fileID: fileID, linked: linked)
    }

    private init<D: DeclGroupSyntax & NamedDeclSyntax>(
        complete declaration: D, original: D, fileName: String, fileID: String?, linked: [any TLALinked.Type]
    ) throws {
        let converter = SourceLocationConverter(fileName: fileName, tree: original.root)
        let base = original.position.utf8Offset
        let portable = fileID ?? "\(declaration.name.text)/\(AuthoredBranchLocation.baseName(of: fileName))"
        func location(from first: some SyntaxProtocol, through last: some SyntaxProtocol) -> String {
            let start = converter.location(for: .init(utf8Offset: base + first.positionAfterSkippingLeadingTrivia.utf8Offset))
            let finish = converter.location(for: .init(utf8Offset: base + last.endPositionBeforeTrailingTrivia.utf8Offset))
            return AuthoredBranchLocationSpelling.literal(file: fileName, line: start.line, column: start.column,
                endLine: finish.line, endColumn: finish.column, fileID: portable)
        }
        // Attached macros receive the declaration as a detached syntax root. Synthetic binders use offsets in that root.
        let verified = try ModelSourceCompiler.parseAndVerifyRetainingSpecification(declaration.detached,
            linked: LinkedDeclarations(linked),
            armLocation: { location(from: $0, through: $1) },
            invariantLocation: { location(from: $0, through: $0) })
        compilation = verified.model
        parsedSpecification = verified.parsed
        specification = verified.specification
        let sourceHost = Self.typePath(containing: Syntax(original))
        sourceMachinePath = sourceHost + String(verified.model.machineTypeName.dropFirst(verified.model.typeName.count))
        sourceTargetPaths = Self.resolveLocalTargets(verified.model.program.generatedRefinements.map(\.targetModelType),
            at: Syntax(original))
    }

    /// Selects one top-level model. Supply its Swift module and file as `fileID` when known.
    public init(
        source: String, declarationNamed name: String, fileName: String = "<source>",
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        self = try AuthoredSwiftSource.withCompilerStack {
            let declaration = try Self.sourceDeclaration(in: source, named: name)
            return try Self(declaration: declaration, fileName: fileName, fileID: fileID, linked: linked)
        }
    }

    package static func sourceDeclaration(in source: String, named name: String) throws -> any DeclGroupSyntax & NamedDeclSyntax {
        let file = try AuthoredSwiftSource.parse(source)
        try StandardTypeExtensions.reject(in: file)
        // Keep the declaration attached so source locations still refer to the caller's file.
        let models = file.statements.compactMap { item -> (any DeclGroupSyntax & NamedDeclSyntax)? in
            if let model = item.item.as(StructDeclSyntax.self), model.name.text == name { return model }
            if let model = item.item.as(EnumDeclSyntax.self), model.name.text == name { return model }
            return nil
        }
        guard models.count == 1, let declaration = models.first else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: name,
                expected: "one model declaration in a valid Swift source file",
                actual: "found \(models.count) matching declarations",
                nextSafeAction: "Supply the model's source and Swift declaration name.")
        }
        return declaration
    }

    public init(contentsOf file: URL, declarationNamed name: String,
                fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked) throws {
        try self.init(source: String(contentsOf: file, encoding: .utf8), declarationNamed: name,
                      fileName: file.path, fileID: fileID, linked: linked)
    }

    /// The same member declarations the attached macro emits from this resolved program.
    public func nativeMembers() throws -> [DeclSyntax] {
        try SwiftBackend.members(for: compilation)
    }

    // An intact nested declaration supplies its enclosing path. A detached slice supplies
    // only its leaf, so it can validate the body and machine name but cannot establish ownership.
    private func emitsMachine<M>(_ machine: M.Type) -> Bool {
        // A generic model's machine reflects with its type arguments, `M<SwiftTLA.ModelValue>.Machine`; the
        // compiled name has none.
        var name = ""
        var depth = 0
        for character in String(reflecting: machine) {
            switch character {
            case "<": depth += 1
            case ">": depth -= 1
            default: if depth == 0 { name.append(character) }
            }
        }
        if sourceMachinePath == compilation.machineTypeName {
            return name.hasSuffix("." + sourceMachinePath)
        }
        // Reflection includes the Swift module. The retained source path starts at the outermost type.
        return name.split(separator: ".", maxSplits: 1).last == sourceMachinePath[...]
    }

    private static func typePath(containing declaration: Syntax) -> String {
        var names: [String] = []
        var ancestor: Syntax? = declaration
        while let scope = ancestor {
            if let extensionDecl = scope.as(ExtensionDeclSyntax.self) {
                names.append(extensionDecl.extendedType.trimmedDescription)
            } else if scope.isProtocol(DeclGroupSyntax.self), let owner = scope.asProtocol(NamedDeclSyntax.self) {
                names.append(owner.name.sourceIdentifierName)
            }
            ancestor = scope.parent
        }
        return names.reversed().joined(separator: ".")
    }

    /// Qualifies a relative target when its first name is declared in an enclosing source scope.
    /// A declaration in the nearest scope shadows an equally named declaration farther out.
    private static func resolveLocalTargets(_ targets: [String], at declaration: Syntax) -> [String: String] {
        guard !targets.isEmpty else { return [:] }
        var resolved: [String: String] = [:]
        var ancestor: Syntax? = declaration
        while let node = ancestor {
            if let scope = node.asProtocol(DeclGroupSyntax.self) {
                let localTypes = Set(scope.memberBlock.members.compactMap { member -> String? in
                    if let alias = member.decl.as(TypeAliasDeclSyntax.self) { return alias.name.sourceIdentifierName }
                    guard member.decl.isProtocol(DeclGroupSyntax.self) else { return nil }
                    return member.decl.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName
                })
                for target in targets where resolved[target] == nil {
                    guard let head = target.split(separator: ".", maxSplits: 1).first,
                          localTypes.contains(String(head)) else { continue }
                    resolved[target] = typePath(containing: node) + "." + target
                }
            }
            ancestor = node.parent
        }
        return resolved
    }

    public var refinementTargetNames: [String] {
        compilation.program.generatedRefinements.map(\.targetModelType)
    }

    /// The compiled validation owns its parameter bindings and property selection.
    public func render(validation name: String? = nil,
        linking targets: [CompiledModel] = []) throws -> RenderedSpecification {
        try compilation.program.render(validation: name, refinementTargets: linkedPrograms(targets), sourceTargetPaths: sourceTargetPaths)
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
            return try compilation.program.render(external: scenario, parameters: parameters,
                refinementTargets: linkedPrograms(targets), sourceTargetPaths: sourceTargetPaths)
        }
        return try compilation.program.render(validation: scenario.name, publicActions: scenario.formalInteractions(),
            refinementTargets: linkedPrograms(targets), sourceTargetPaths: sourceTargetPaths)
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
        try compilation.program.render(validation: nil, configuration: configuration, refinementTargets: linkedPrograms(targets),
            sourceTargetPaths: sourceTargetPaths)
    }

    private func linkedPrograms(_ targets: [CompiledModel]) throws -> [String: CompiledRefinementLink] {
        var result: [String: CompiledRefinementLink] = [:]
        for target in targets {
            let linked = CompiledRefinementLink(program: target.program, includesControl: target.compilation.isParameterlessRefinementTarget,
                sourceTargetPaths: target.sourceTargetPaths)
            guard result.updateValue(linked, forKey: target.sourceMachinePath) == nil else {
                throw CompiledValueType.diagnostic("refinements", "duplicate target " + target.sourceMachinePath)
            }
        }
        return result
    }
}

/// A model's steps run the author's Swift as the compiler resolved it. A same-module extension of a standard type can
/// add a method that Swift prefers to the standard one, so the run changes while the exported TLA+ does not.
/// The attached macro sees only the model declaration; this check runs where the whole file is read.
package enum StandardTypeExtensions {
    static let standardTypes: Set<String> = [
        "Set", "Array", "Dictionary", "Optional", "Range", "ClosedRange", "String", "Int", "Bool"
    ]

    package static func reject(in file: SourceFileSyntax) throws {
        let finder = Finder(viewMode: .sourceAccurate)
        finder.walk(file)
        guard let first = finder.found.first else { return }
        let type = first.type
        throw SourceParseDiagnostic(
            message: "An extension of `\(type)` in a model file can change what the model's Swift does "
                + "without changing the exported TLA+. Move it out or rename the method.",
            source: first.member, expected: "no method, subscript or operator in an extension of `\(type)` in a model file",
            nextSafeAction: "Move the extension to a file that is not a model file, or give the member a name "
                + "that the standard library does not use.")
    }

    /// The standard type an extension names, with `Swift.`, generic arguments and sugar removed.
    static func standardType(_ type: TypeSyntax) -> String? {
        let name: String?
        if type.is(ArrayTypeSyntax.self) {
            name = "Array"
        } else if type.is(DictionaryTypeSyntax.self) {
            name = "Dictionary"
        } else if type.is(OptionalTypeSyntax.self) {
            name = "Optional"
        } else if let member = type.as(MemberTypeSyntax.self) {
            name = member.baseType.as(IdentifierTypeSyntax.self)?.name.text == "Swift" ? member.name.text : nil
        } else {
            name = type.as(IdentifierTypeSyntax.self)?.name.text
        }
        return name.flatMap { standardTypes.contains($0) ? $0 : nil }
    }

    private final class Finder: SyntaxVisitor {
        var found: [(type: String, member: DeclSyntax)] = []

        override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
            guard let type = StandardTypeExtensions.standardType(node.extendedType) else { return .skipChildren }
            for item in node.memberBlock.members
            where item.decl.is(FunctionDeclSyntax.self) || item.decl.is(SubscriptDeclSyntax.self) {
                found.append((type, item.decl))
            }
            return .skipChildren
        }
    }
}

private enum CustomEqualityFinder {
    /// Model declarations and action payload declarations are the two local scopes read by the type resolver.
    static func declarations(in members: MemberBlockItemListSyntax, actionNamespace: String?) -> (enums: Set<String>, records: Set<String>) {
        var enums: Set<String> = []
        var records: Set<String> = []
        func collect(in members: MemberBlockItemListSyntax, enumPrefix: String) {
            for member in members {
                if let record = member.decl.as(StructDeclSyntax.self), hasPossibleWitness(in: record.memberBlock.members) {
                    records.insert(SourceTypeResolver.qualifiedName(of: record))
                }
                guard let enumeration = member.decl.as(EnumDeclSyntax.self) else { continue }
                if hasPossibleWitness(in: enumeration.memberBlock.members) {
                    enums.insert(enumPrefix + enumeration.name.text)
                    enums.insert(enumPrefix + enumeration.name.sourceIdentifierName)
                }
                if enumPrefix.isEmpty, enumeration.name.text == actionNamespace {
                    collect(in: enumeration.memberBlock.members, enumPrefix: enumeration.name.text + ".")
                }
            }
        }
        collect(in: members, enumPrefix: "")
        return (enums, records)
    }

    private static func hasPossibleWitness(in members: MemberBlockItemListSyntax) -> Bool {
        members.contains { member in
            guard let function = member.decl.as(FunctionDeclSyntax.self),
                  function.signature.effectSpecifiers?.asyncSpecifier == nil else { return false }
            let signature = function.signature
            let parameters = signature.parameterClause.parameters
            let isStatic = function.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" }
            switch function.name.text {
            case "hash":
                guard !isStatic, parameters.count == 1, let parameter = parameters.first, parameter.firstName.text == "into",
                      let type = parameter.type.as(AttributedTypeSyntax.self),
                      type.specifiers.contains(where: { $0.as(SimpleTypeSpecifierSyntax.self)?.specifier.text == "inout" })
                else { return false }
                return canNameNominalType(type.baseType)
            case "==":
                return isStatic && parameters.count == 2 && parameters.allSatisfy { canNameNominalType($0.type) }
            default:
                return false
            }
        }
    }

    /// Named types can be aliases or generic parameters, including qualified spellings. Rule out shapes
    /// that cannot be the enclosing enum/record or Swift's Hasher without resolving those names.
    private static func canNameNominalType(_ type: TypeSyntax) -> Bool {
        switch type.kind {
        case .arrayType, .dictionaryType, .functionType, .metatypeType, .optionalType, .implicitlyUnwrappedOptionalType:
            return false
        default:
            return true
        }
    }
}
