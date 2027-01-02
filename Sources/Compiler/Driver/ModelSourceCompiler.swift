import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import struct SwiftTLACheckedModel.SourceSpan
import enum SwiftTLACheckedModel.Stmt
import Foundation
import SwiftSyntax
import SwiftTLA
@_exported import SwiftTLAStandardLibraries
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

// MARK: - Shared parsing and verification

package enum ModelSourceCompiler {
    package static let standardLinks = LinkedDeclarations(TLAStandardLibrary.linked)
    package static let standardImports = Gate.declarations(standardLinks.gateSourceTexts)

    package static func modelAttribute(in declaration: some DeclGroupSyntax) -> AttributeSyntax? {
        Gate.modelAttribute(in: declaration)
    }

    package static func isParameterlessRefinementTarget(_ declaration: some DeclGroupSyntax) -> Bool {
        if declaration.is(EnumDeclSyntax.self) || isStructModel(declaration),
           let attribute = modelAttribute(in: declaration),
           let flag = attribute.arguments?.as(LabeledExprListSyntax.self)?.first(where: { $0.label?.text == "refinementTarget" }) {
            return flag.expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
        }
        let parents = declaration.as(StructDeclSyntax.self)?.inheritanceClause?.inheritedTypes
        return parents?.contains { $0.type.trimmedDescription.split(separator: ".").last == "ParameterlessGeneratedModel" } == true
    }

    /// One eligibility decision for the member emitter, the extension macro and CompiledModel.
    /// Refinement mappings preserve the same process and action dispatch as the concrete value.
    package static func supportsValueStep(_ model: some DeclGroupSyntax, checked: Gate.DeclarationResult) -> Bool {
        guard checked.loadsFromStruct, let formal = checked.model,
              !Gate.hasMembers(model) else { return false }
        // A stored child with no actions contributes a real, empty process roster.
        return !formal.actions.isEmpty || !formal.fields.isEmpty
    }

    /// Identify the authoring form before checking its members so malformed clauses get their own diagnostic.
    package static func isStructModel(_ declaration: some DeclGroupSyntax) -> Bool {
        Gate.isStructModel(declaration)
    }

    /// Keep the exact declaration that supplied the machine for State, Action and initializer generation.
    package static func parseForExpansion(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations = standardLinks,
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        invariantLocation: ((Syntax) -> String?)? = nil,
        own: WiredSystemSyntax.System.Own? = nil, checked: Gate.DeclarationResult? = nil, targetBinding: Bool = false
    ) throws -> (model: MacroCompilation, authored: StructModelSyntax, declarations: [DeclSyntax]) {
        guard let input = declaration.as(StructDeclSyntax.self), own == nil || own?.declaration.id == input.id else {
            throw ModelMacroError.invalidHost
        }
        let read = try verifiedModel(input, linked: linked, armLocation: armLocation,
            invariantLocation: invariantLocation, own: own, checked: checked, targetBinding: targetBinding)
        return (read.model, read.source.authored, read.source.declarations)
    }

    /// What the syntax parser read from one model declaration, before compilation.
    struct ParsedModel {
        let authored: StructModelSyntax
        let declarations: [DeclSyntax]
        let typeName: String
        let members: MemberBlockItemListSyntax
        let header: SpecTypeHeader
        let effects: String?
        let sourceMetadata: SourceTypeMetadata
        /// The shared declarations of linked modules that the model's types name: top-level Swift types.
        let sharedTypeNames: Set<String>
        let sharedDeclarations: [DeclSyntax]
        let parsed: ModelParser.ParsedSource
        var specification: TLASpec { parsed.specification }
        var sourceTypeResolver: SourceTypeResolver { SourceTypeResolver(metadata: sourceMetadata) }
    }

    private static func parsedModel(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        checked: Gate.DeclarationResult, throwingMethods: Set<String> = [], holder: WiredSystemSyntax.System.Own?, targetBinding: Bool
    ) throws -> ParsedModel {
        guard let structure = declaration.as(StructDeclSyntax.self) else { throw ModelMacroError.invalidHost }
        let typeName = structure.name.text
        if var model = try StructModelSyntax.read(declaration, checked: checked, holder: holder), let header = checked.header {
            model.throwingMethods = throwingMethods
            return try parsedStructModel(model, moduleName: header.name.tla ?? header.name.swift, typeParameters: header.keyParameters,
                linked: linked, boundValues: checked.usedSharedValues, armLocation: armLocation, targetBinding: targetBinding)
        }
        throw SourceParseDiagnostic(message: "'\(typeName)' declares no state, actions, process, or assumptions.",
            source: declaration, expected: "a supported @TLAModel declaration",
            nextSafeAction: "Declare @Action methods or an @Process method. For an assumption-only model, "
                + "declare a Boolean @Assumption property.")
    }

    package static func requireStructAuthoring(_ declaration: some DeclGroupSyntax) throws {
        if let source = Gate.invalidModelHost(in: declaration) {
            throw SourceParseDiagnostic(message: Gate.modelHostMessage, source: source,
                expected: "a @TLAModel struct", nextSafeAction: "Declare the model as a struct. Run the model directly or through its Actor.")
        }
    }

    /// Reads an authored struct's members and supplies the generated State, Configuration and Action
    /// declarations to the shared source type resolver.
    private static func parsedStructModel(
        _ model: StructModelSyntax, moduleName: String, typeParameters: [String], linked: LinkedDeclarations, boundValues: Set<String>,
        armLocation: ((Syntax, Syntax) -> String?)?, targetBinding: Bool
    ) throws -> ParsedModel {
        let declaration = model.model
        let memberList = model.layoutMembers
        let header = model.header
        try validateActionNamePlacement(in: memberList, registeredAction: header.actions)
        let declarations = try model.generatedDeclarations(targetBinding: targetBinding)
        let withGenerated = MemberBlockItemListSyntax(Array(memberList) + declarations.map { MemberBlockItemSyntax(decl: $0) })
        var input = try ModelParser.ParseInput(name: moduleName, structModel: model)
        let shared = linked.sharedDeclarations(namedIn: declaration, typeParameters: typeParameters,
            actionNamespace: header.actions, fieldTypes: fieldTypes(of: model), boundValues: boundValues)
        let sourceMetadata = try SourceDeclarationTypes.metadata(in: withGenerated, actionNamespace: header.actions,
            typeParameters: typeParameters, linked: shared, structOwner: declaration.name.sourceIdentifierName)
        input.sourceTypes = sourceMetadata
        input.linked = linked
        input.armLocation = armLocation
        input.effectBinding = model.effectDeclaration != nil || model.processes.contains { $0.plan.waiting != nil } ? "outputs" : nil
        return ParsedModel(authored: model, declarations: declarations, typeName: model.typeName, members: withGenerated, header: header,
            effects: header.effects.map { $0 + "Requests" },
            sourceMetadata: sourceMetadata,
            sharedTypeNames: Set(shared.compactMap { $0.asProtocol(NamedDeclSyntax.self)?.name.text })
                .subtracting(memberList.compactMap { $0.decl.asProtocol(NamedDeclSyntax.self)?.name.text }),
            sharedDeclarations: shared, parsed: try ModelParser.parse(input))
    }

    /// The type each stored field names, written on it or, without an annotation, by its initial value
    /// (`var graph = StateGraph(count: 0)`): a constructor can name a shared type that appears nowhere else.
    private static func fieldTypes(of model: StructModelSyntax) -> [TokenSyntax] {
        (model.settings + model.state).compactMap { field -> TokenSyntax? in
            if let annotation = field.binding.typeAnnotation { return annotation.type.as(IdentifierTypeSyntax.self)?.name }
            return field.binding.initializer.flatMap { AuthoredStateField.namedType(of: $0.value) }
        }
    }

    private static func validateActionNamePlacement(in members: [MemberBlockItemSyntax], registeredAction: String?) throws {
        for member in members {
            guard let enumeration = member.decl.as(EnumDeclSyntax.self), enumeration.name.text != registeredAction else { continue }
            // A model-value enum's case names its TLC model value.
            if SourceDeclarationTypes.isModelValueEnum(SourceDeclarationTypes.inheritedTypeNames(of: enumeration)) { continue }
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

    fileprivate static func composedModel(_ model: StructDeclSyntax) -> SourceParseDiagnostic {
        SourceParseDiagnostic(message: "`CompiledModel` returns one native program. Check the composed system "
            + "through its authored model value. For TLA+ export, use the module gate through "
            + "`swifttla-export`.", source: model.name)
    }

    fileprivate static func verifiedModel(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)?,
        invariantLocation: ((Syntax) -> String?)?,
        own: WiredSystemSyntax.System.Own? = nil, checked: Gate.DeclarationResult? = nil, targetBinding: Bool = false
    ) throws -> (model: MacroCompilation, source: ParsedModel, specification: LoweredModule) {
        try AuthoredSwiftSource.requireComplete(declaration)
        try ModelWordSyntax.rejectOldSpellings(in: declaration)
        guard let model = declaration.as(StructDeclSyntax.self) else { throw ModelMacroError.invalidHost }
        // The source driver has no macro callback. Preserve the same checked
        // identities and dependencies before normalizing throwing methods.
        let checked = own?.checked ?? checked ?? Gate.check(declaration: model,
            shared: linked.target?.imports ?? Gate.declarations(linked.gateSourceTexts))
        // The attached macro stops at the same refusals.
        if let issue = checked.bodyErrors.first { throw SourceParseDiagnostic(message: issue.message, source: issue.node) }
        // The machine reads only the gate's checked model. A declaration read alone that names the rest of its target
        // gets its machine from the SwiftTLAGate plugin instead (`needsTargetNames`), so this is a model that can't.
        guard checked.model != nil else { throw unreadModel(model, checked: checked) }
        // The gate reads a typed `throws(SomeError)`, but the generated machine takes only the library's refusal so far.
        if let typed = Self.typedThrows(in: model, layout: own?.layout) {
            throw SourceParseDiagnostic(message: Self.typedThrowsMessage, source: typed)
        }
        // This entry point returns one native program. The macro composes member
        // machines and the module gate resolves their declarations for export.
        if own == nil, try WiredSystemSyntax.read(model, checked: checked) != nil {
            throw composedModel(model)
        }
        let throwing = ThrowingActionSyntax(model)
        let normalized = throwing?.declaration ?? model
        func original(_ node: Syntax) -> Syntax { throwing?.original(of: node) ?? node }
        let locate: ((Syntax, Syntax) -> String?)? = armLocation.map { locate in
            { locate(original($0), original($1)) }
        }
        let read = try parsedModel(normalized, linked: linked, armLocation: locate,
            checked: checked, throwingMethods: throwing?.throwingMethods ?? [], holder: own, targetBinding: targetBinding)
        let parsed = read.specification
        do {
            // The attached declaration path also lowers on Swift Testing workers.
            // Lowering needs only the finished AST, never the macro context.
            let compilation = try AuthoredSwiftSource.withCompilerStack { try Pipeline.lower(parsed) }
            // A stateless service can answer inputs or emit outputs. The own part
            // of a system can also act solely on its members.
            let authored = read.authored
            if own == nil, authored.state.isEmpty, authored.actions.isEmpty, authored.processes.isEmpty,
               !authored.properties.contains(where: { $0.role == .assumption }) {
                throw ModelMacroError.emptyState
            }
            let resolver = read.sourceTypeResolver
            let program = try Pipeline.typedIR(compilation, types: resolver)
            // A holder's inputs call the checked operation whole; only a plain model's `@Action` bodies have arms of their own.
            let inputs = authored.holdsMembers ? [] : authored.actions.filter { !$0.isProcessTurn }
            let actionSteps = inputs.compactMap { original(Syntax($0.function)).as(FunctionDeclSyntax.self) }
            var generated = surface(of: read, declaration: normalized, resolver: resolver, checked: checked,
                                 locate: locate, invariantLocation: invariantLocation.map { locate in { locate(original($0)) } },
                                 arms: armLocations(actions: actionSteps, processes: checked.processes, in: model, locate: armLocation),
                                 assertions: assertionLocations(checked, in: model, locate: armLocation))
            generated.actionAssertions = actionAssertions(checked)
            generated.targetBinding = targetBinding
            if let own {
                generated.isOwnPart = true
                generated.emitsValueStep = true
                generated.ownedMembers = own.ownedHandles
                generated.memberSteps = own.memberSteps
                generated.memberActions = own.memberActions
            }
            return (try MacroCompilation(program: program, surface: generated), read, compilation)
        } catch let diagnostic as CompilationDiagnostic {
            var located = diagnostic
            located.sourceOffset = located.sourceOffset ?? read.parsed.declarationLocations.offset(for: located.path)
            throw located
        }
    }

    /// Why a declaration read on its own has no checked model, and so no machine: the gate's first refusal, at the
    /// authored node it names, as the attached macro reports it. A name the declaration can't resolve on its own comes
    /// after the model's own refusals, with the reason the plugin can't resolve it either.
    private static func unreadModel(_ model: StructDeclSyntax, checked: Gate.DeclarationResult) -> SourceParseDiagnostic {
        guard let first = checked.diagnostics.first ?? checked.unresolved.first else {
            return SourceParseDiagnostic(message: "The gate read no model from '\(model.name.text)'.", source: model.name)
        }
        let routed = !checked.diagnostics.isEmpty || Gate.Record.namesMachine(model) ? "" : " A private or fileprivate model, "
            + "or one with a Sendable or Model type parameter, is read only in its own file, so the SwiftTLAGate plugin cannot "
            + "write its machine either; give it internal or wider access and only TLAKey type parameters, or declare what it "
            + "names in the same model."
        return SourceParseDiagnostic(message: first.message + routed, source: first.node)
    }

    /// The authored source of each choice arm, as the gate finds them: the arms of the `@Action` methods in reading order,
    /// then those of the process turns.
    private static func armLocations(
        actions: [FunctionDeclSyntax], processes: [SwiftTLACheckedModel.Model.Process], in model: StructDeclSyntax,
        locate: ((Syntax, Syntax) -> String?)?
    ) -> [Int: String] {
        guard let locate else { return [:] }
        // A process turn's spans are relative to the model the gate read. An action's are in `model`'s own tree.
        let base = model.position.utf8Offset
        let actionArms = actions.flatMap { Gate.choiceArms(in: $0, of: model) }.map {
            SourceSpan(file: $0.file, utf8: ($0.utf8.lowerBound - base)..<($0.utf8.upperBound - base))
        }
        let turns = processes.flatMap { $0.plan?.turns ?? [] }
        var arms: [Int: String] = [:]
        var seen: Set<SourceSpan> = []
        // Each arm is keyed by its place, so one without a location moves no other.
        let keywords: [TokenKind] = [.keyword(.if), .keyword(.guard), .keyword(.else), .keyword(.case), .keyword(.default)]
        for (offset, arm) in (actionArms + turns.flatMap(\.choiceArms)).filter({ seen.insert($0).inserted }).enumerated() {
            let start = AbsolutePosition(utf8Offset: model.position.utf8Offset + arm.utf8.lowerBound)
            let end = AbsolutePosition(utf8Offset: model.position.utf8Offset + arm.utf8.upperBound - 1)
            guard let token = model.token(at: start), token.positionAfterSkippingLeadingTrivia == start,
                  keywords.contains(token.tokenKind), let last = model.token(at: end),
                  let location = locate(Syntax(token), Syntax(last)) else { continue }
            arms[offset] = location
        }
        return arms
    }

    /// The assertions each action reaches, by the action's Swift name, in the order its body reaches them: the order
    /// in which the export and the checker number an action's assertions.
    private static func actionAssertions(_ checked: Gate.DeclarationResult) -> [String: [SourceSpan]] {
        func reached(_ body: [Stmt]) -> [SourceSpan] {
            body.flatMap { statement -> [SourceSpan] in
                switch statement {
                case .assertion(_, let span): [span]
                case .branch(_, let yes, let no, _): reached(yes) + reached(no)
                default: []
                }
            }
        }
        var result: [String: [SourceSpan]] = [:]
        for action in checked.model?.actions ?? [] {
            let sites = reached(action.body)
            if !sites.isEmpty { result[action.name.unescapedSwift] = sites }
        }
        return result
    }

    /// Where each assertion of the actions and processes is: the opening parenthesis of its `assert` call, which is
    /// where the model's `assert` says it failed (`#line`, `#column`).
    private static func assertionLocations(
        _ checked: Gate.DeclarationResult, in model: StructDeclSyntax, locate: ((Syntax, Syntax) -> String?)?
    ) -> [SourceSpan: String] {
        guard let locate else { return [:] }
        var locations: [SourceSpan: String] = [:]
        let sites = checked.processes.flatMap { $0.plan?.assertionSites ?? [] } + actionAssertions(checked).values.flatMap(\.self)
        for site in sites where locations[site] == nil {
            let start = AbsolutePosition(utf8Offset: model.position.utf8Offset + site.utf8.lowerBound)
            guard let token = model.token(at: start) else { continue }
            var node: Syntax? = Syntax(token)
            while let current = node, !current.is(FunctionCallExprSyntax.self) { node = current.parent }
            guard let paren = node?.as(FunctionCallExprSyntax.self)?.leftParen,
                  let location = locate(Syntax(paren), Syntax(paren)) else { continue }
            locations[site] = location
        }
        return locations
    }

    /// The facts the generated Swift takes from the model's source: the author's syntax (`StructModelSyntax`) and the gate's
    /// checked result. Nothing here reads the old parser's output.
    private static func surface(
        of read: ParsedModel, declaration: some DeclGroupSyntax, resolver: SourceTypeResolver,
        checked: Gate.DeclarationResult, locate: ((Syntax, Syntax) -> String?)?, invariantLocation: ((Syntax) -> String?)?,
        arms: [Int: String], assertions: [SourceSpan: String]
    ) -> GeneratedSurface {
        let metadata = read.sourceMetadata
        var surface = GeneratedSurface(typeName: read.typeName)
        surface.checked = checked.model
        // The library helpers the gate reached, transitively: the generated Swift calls them.
        surface.implementationDependencies = checked.libraryBodies
        // The resolver already followed these type references transitively.
        for shared in read.sharedDeclarations {
            if let name = shared.asProtocol(NamedDeclSyntax.self)?.name.text {
                surface.implementationDependencies?["type:" + name] = shared.trimmedDescription
            } else {
                surface.implementationDependencies = nil
            }
        }
        surface.namespace = read.authored.holdsMembers || declaration.is(EnumDeclSyntax.self) || isStructModel(declaration)
        surface.shadowedSwiftCollections = Set(["Set", "Dictionary"].filter { name in
            declaration.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName == name || metadata.typeParameters.contains(name)
                || read.sharedTypeNames.contains(name) || SourceDeclarationTypes.declaresMember(named: name, in: read.members)
        })
        let authored = read.authored
        surface.actionCases = authored.actionCases
        for action in authored.actions {
            let function = Syntax(action.function)
            surface.actionLocations[action.swiftName] = locate?(function, function)
        }
        surface.authoredStruct = authored.generatedMachineFacts
        // The gate's parameters that take what the holder sends, named in declaration order.
        for action in authored.actions {
            guard let input = action.input,
                  let sent = surface.authoredStruct?.actions[input.name.unescapedSwift]?.sentByHolder else { continue }
            surface.authoredStruct?.sentByHolder += sent.sorted().map { "`\(action.swiftName)`'s `\(action.parameters[$0].name)`" }
        }
        // Which of the author's steps run in place on the struct, as the gate read them.
        let names = Set(authored.actions.map(\.function.name.sourceIdentifierName))
        surface.authoredStruct?.inPlaceSteps = checked.inPlaceSteps.intersection(names)
        surface.authoredStruct?.pickingSteps = checked.pickingSteps.intersection(names)
        surface.authoredStruct?.choosingInputs = checked.choosingInputs ?? names
        surface.authoredStruct?.stillSteps = checked.stillSteps.intersection(names)
        surface.authoredStruct?.refusingSteps = checked.refusingSteps.intersection(names)
        surface.authoredStruct?.writtenFields = checked.writtenFields
        for field in authored.settings {
            let name = field.identifier.sourceIdentifierName
            if field.variable.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "In" }) {
                surface.constrainedConfigurationFields.insert(name)
            }
            if let syntax = field.binding.typeAnnotation?.type, let authored = try? resolver.authoredSwiftType(for: syntax) {
                surface.authoredConfigurationTypes[name] = authored
            }
        }
        let recordIdentities = metadata.structs.values
            .filter { SourceDeclarationTypes.inheritedTypeNames(in: $0.inheritanceClause).contains("FormalCollectionElement") }
            .map { SourceTypeResolver.qualifiedName(of: $0) }
        surface.sourceSetIdentities = Set(metadata.enums.filter(\.ownsSetIdentity).map(\.typeName)).union(recordIdentities)
        let customEquality = CustomEqualityFinder.declarations(in: read.members, actionNamespace: read.header.actions)
        surface.customEqualityTypes = Set(customEquality.enums.flatMap { [CompiledValueType.named($0), .named($0 + "?")] })
        surface.sharedTypeNames = read.sharedTypeNames
        for name in metadata.structs.keys { _ = try? resolver.resolve(name) }
        let sourceIdentities = surface.sourceSetIdentities
        // The resolver sees a detached list of members. Keep nominal identity stable and qualify
        // nested records with the declaring model wherever generated Swift references them.
        let nested = Set(metadata.structQualifications.values)
        for (type, record) in resolver.authoredRecords {
            guard case .nominalRecord(let name, _) = type else { continue }
            let spelling = nested.contains(record.declarationName) ? read.typeName + "." + name : name
            surface.authoredRecords[type] = (spelling, record.fields)
            if sourceIdentities.contains(record.declarationName) { surface.sourceSetIdentities.insert(name) }
            if customEquality.records.contains(record.declarationName) {
                surface.customEqualityTypes.insert(type)
            }
        }
        surface.isParameterlessRefinementTarget = isParameterlessRefinementTarget(declaration)
        surface.emitsValueStep = supportsValueStep(declaration, checked: checked)
        surface.branchLocations = arms
        surface.assertionLocations = assertions
        for property in authored.properties where property.role == .invariant && !property.check.readsPrevious {
            surface.invariantLocations[property.name] = invariantLocation?(Syntax(property.declaration))
        }
        for refinement in authored.refinements {
            guard let property = refinement.variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self) else { continue }
            surface.refinementGetters[refinement.declaration.formalName] = property.identifier.text
        }
        surface.effectsType = read.effects
        surface.authoredHeader = read.header
        return surface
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
        try self.init(declaration: original, fileName: fileName, fileID: fileID, links: LinkedDeclarations(linked))
    }

    /// With `checked`, the gate read the declaration's whole file, so the declaration stays in that file.
    package init<D: DeclGroupSyntax & NamedDeclSyntax>(
        declaration original: D, fileName: String = "<source>", fileID: String? = nil, links: LinkedDeclarations,
        checked: Gate.DeclarationResult? = nil
    ) throws {
        let declaration = try AuthoredSwiftSource.complete(original)
        try ModelSourceCompiler.requireStructAuthoring(declaration)
        let converter = SourceLocationConverter(fileName: fileName, tree: original.root)
        let base = checked == nil ? original.position.utf8Offset : 0
        let portable = fileID ?? "\(declaration.name.text)/\(AuthoredBranchLocation.baseName(of: fileName))"
        func location(from first: some SyntaxProtocol, through last: some SyntaxProtocol) -> String {
            let start = converter.location(for: .init(utf8Offset: base + first.positionAfterSkippingLeadingTrivia.utf8Offset))
            let finish = converter.location(for: .init(utf8Offset: base + last.endPositionBeforeTrailingTrivia.utf8Offset))
            return AuthoredBranchLocationSpelling.literal(file: fileName, line: start.line, column: start.column,
                endLine: finish.line, endColumn: finish.column, fileID: portable)
        }
        // Attached macros receive the declaration as a detached syntax root. Synthetic binders use offsets in that root.
        let verified = try ModelSourceCompiler.verifiedModel(checked == nil ? declaration.detached : declaration,
            linked: links,
            armLocation: { location(from: $0, through: $1) },
            invariantLocation: { location(from: $0, through: $0) }, checked: checked)
        compilation = verified.model
        parsedSpecification = verified.source.specification
        specification = verified.specification
        let sourceHost = Self.typePath(containing: Syntax(original))
        sourceMachinePath = sourceHost
    }

    /// Selects one top-level model. Supply its Swift module and file as `fileID` when known.
    public init(
        source: String, declarationNamed name: String, fileName: String = "<source>",
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        self = try AuthoredSwiftSource.withCompilerStack {
            let declaration = try Self.sourceDeclaration(in: source, named: name)
            do {
                return try Self(declaration: declaration, fileName: fileName, fileID: fileID, linked: linked)
            } catch {
                switch Self.targetRead(of: declaration, named: name, fileName: fileName, linked: linked) {
                case .refused(let refusal): throw refusal
                case .read(let checked):
                    return try Self(declaration: declaration, fileName: fileName, fileID: fileID,
                                    links: LinkedDeclarations(linked), checked: checked)
                case nil: throw error
                }
            }
        }
    }

    /// A model read alone may stop at names its siblings declare. The SwiftTLAGate plugin reads the whole target,
    /// so the source driver reads the whole file the same way and reports the plugin's refusal at its own node.
    private enum TargetRead {
        case refused(SourceParseDiagnostic)
        case read(Gate.DeclarationResult)
    }

    private static func targetRead(
        of declaration: some DeclGroupSyntax, named name: String, fileName: String, linked: [any TLALinked.Type]
    ) -> TargetRead? {
        guard let model = declaration.as(StructDeclSyntax.self), let file = declaration.root.as(SourceFileSyntax.self)
        else { return nil }
        // The model's calls of a library function, `Library.function(...)`, with the library's name.
        let libraryCalls = model.tokens(viewMode: .sourceAccurate).compactMap { token -> (String, FunctionCallExprSyntax)? in
            guard let receiver = token.parent?.as(DeclReferenceExprSyntax.self),
                  let callee = receiver.parent?.as(MemberAccessExprSyntax.self), callee.base?.id == receiver.id,
                  let call = callee.parent?.as(FunctionCallExprSyntax.self) else { return nil }
            return (receiver.baseName.text, call)
        }
        // Two linked libraries of one name give the gate neither, so say which call is ambiguous.
        let links = LinkedDeclarations(linked)
        for (name, call) in libraryCalls {
            guard case .ambiguous(let names)? = links.librarySources[name] else { continue }
            return .refused(SourceParseDiagnostic(
                message: "Ambiguous linked Swift library '\(name)'.", source: call,
                expected: "one linked library named '\(name)'", actual: names.joined(separator: ", "),
                nextSafeAction: "Link only the intended library or give the libraries distinct Swift names."))
        }
        guard case let texts = links.gateSourceTexts,
              Gate.check(declaration: model.detached, shared: Gate.declarations(texts)).needsTargetNames,
              case let target = Gate.checkedDeclaration(named: name, in: file, file: fileName, linked: texts) else { return nil }
        if let first = target.diagnostics.first, first.span.file != fileName,
           let library = Gate.libraryName(in: first.span.file, linked: texts),
           let call = libraryCalls.first(where: { $0.0 == library })?.1 {
            // A refusal inside a linked library is reported at the model's call of it.
            return .refused(SourceParseDiagnostic(message: "In the linked library `\(library)`: " + first.message, source: call))
        }
        if let first = target.diagnostics.first,
           let token = file.token(at: AbsolutePosition(utf8Offset: first.span.utf8.lowerBound)) {
            // The refusal names a span; report the widest node that starts there and fits in it.
            var node = Syntax(token)
            while let parent = node.parent, parent.positionAfterSkippingLeadingTrivia == node.positionAfterSkippingLeadingTrivia,
                  parent.endPositionBeforeTrailingTrivia.utf8Offset <= first.span.utf8.upperBound {
                node = parent
            }
            return .refused(SourceParseDiagnostic(message: first.message, source: node))
        }
        return target.declaration.map(TargetRead.read)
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
        // A generic model's machine reflects with its type arguments, `M<SwiftTLA.ModelValue>`; the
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
        if sourceMachinePath == compilation.typeName {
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

    /// Tie a native run to the same source declaration before choosing its formal checks.
    package func validatedIdentity<Scenario: ModelValidationScenario>(for scenario: Scenario) throws -> CompilationIdentity {
        guard scenario.compilationIdentity == compilation.program.identity.value,
              emitsMachine(Scenario.Machine.self) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering, path: scenario.name,
                expected: compilation.typeName, actual: String(describing: Scenario.Machine.self),
                nextSafeAction: "Supply a scenario generated from the same model declaration.")
        }
        return compilation.program.identity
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
        members.contains { $0.decl.as(FunctionDeclSyntax.self).map(Gate.mayDefineIdentity) == true }
    }
}

extension ModelSourceCompiler {
    package static let typedThrowsMessage = "A model method can throw SwiftTLA.Refusal. Write `throws(Refusal)` or `throws`."

    /// The first unsupported thrown type on a method of this model.
    private static func typedThrows(in model: StructDeclSyntax, layout: Set<Int>?) -> TypeSyntax? {
        for (index, member) in model.memberBlock.members.enumerated() where layout?.contains(index) != false {
            if let clause = member.decl.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.throwsClause,
               !SourceDeclarationTypes.throwsRefusal(clause) { return clause.type }
        }
        return nil
    }
}
