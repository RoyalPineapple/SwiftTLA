import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import struct SwiftTLACheckedModel.SourceSpan
import Foundation
import SwiftSyntax
import SwiftTLA
@_exported import SwiftTLAStandardLibraries
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

// MARK: - Shared parsing and verification

package enum ModelSourceCompiler {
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
    /// A refinement target has no held operations. Composed models supply their own dispatch.
    package static func supportsValueStep(_ model: some DeclGroupSyntax, checked: Gate.DeclarationResult) -> Bool {
        checked.loadsFromStruct && checked.model?.actions.isEmpty == false
            && !Gate.hasMembers(model) && !isParameterlessRefinementTarget(model)
    }

    /// Identify the authoring form before checking its members so malformed clauses get their own diagnostic.
    package static func isStructModel(_ declaration: some DeclGroupSyntax) -> Bool {
        Gate.isStructModel(declaration)
    }

    /// Keep the exact declaration that supplied the machine for State, Action and initializer generation.
    package static func parseForExpansion(
        _ declaration: some DeclGroupSyntax, linked: [any TLALinked.Type] = TLAStandardLibrary.linked,
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        invariantLocation: ((Syntax) -> String?)? = nil,
        ownPart: Bool = false, checked: Gate.DeclarationResult? = nil
    ) throws -> (model: MacroCompilation, authored: StructModelSyntax, declarations: [DeclSyntax]) {
        let read = try verifiedModel(declaration, linked: LinkedDeclarations(linked), armLocation: armLocation,
            invariantLocation: invariantLocation, ownPart: ownPart, checked: checked)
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
        invariantLocation: ((Syntax) -> String?)? = nil,
        checked: Gate.DeclarationResult, throwingMethods: Set<String> = [], ownPart: Bool = false
    ) throws -> ParsedModel {
        guard let structure = declaration.as(StructDeclSyntax.self) else { throw ModelMacroError.invalidHost }
        let typeName = structure.name.text
        if var model = try StructModelSyntax.read(declaration, checked: checked), let header = checked.header {
            model.throwingMethods = throwingMethods
            // The own part is read from the struct without its members, so its header no longer says it holds them.
            model.holdsMembers = model.holdsMembers || ownPart
            return try parsedStructModel(model, moduleName: header.name.tla ?? header.name.swift, typeParameters: header.keyParameters,
                linked: linked, armLocation: armLocation,
                invariantLocation: invariantLocation)
        }
        throw SourceParseDiagnostic(message: "'\(typeName)' declares no state, actions, process, or assumptions.",
            source: declaration, expected: "a supported @TLAModel declaration",
            nextSafeAction: "Declare @Action methods or an @Process method. For an assumption-only model, "
                + "declare a Boolean @Assumption property.")
    }

    package static func requireStructAuthoring(_ declaration: some DeclGroupSyntax) throws {
        if let source = Gate.invalidModelHost(in: declaration) {
            throw SourceParseDiagnostic(message: Gate.modelHostMessage, source: source,
                expected: "a @TLAModel struct", nextSafeAction: "Declare the model as a struct. Use the generated Machine or Actor to execute it.")
        }
    }

    /// Reads an authored struct's members and supplies the generated State, Configuration and Action
    /// declarations to the shared source type resolver.
    private static func parsedStructModel(
        _ model: StructModelSyntax, moduleName: String, typeParameters: [String], linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)?, invariantLocation: ((Syntax) -> String?)?
    ) throws -> ParsedModel {
        let declaration = model.model
        let memberList = declaration.memberBlock.members
        let header = model.header
        try validateActionNamePlacement(in: memberList, registeredAction: header.actions)
        let declarations = try model.generatedDeclarations()
        let withGenerated = MemberBlockItemListSyntax(Array(memberList) + declarations.map { MemberBlockItemSyntax(decl: $0) })
        var input = try ModelParser.ParseInput(name: moduleName, structModel: model)
        let shared = try linked.sharedDeclarations(namedIn: declaration, typeParameters: typeParameters,
            actionNamespace: header.actions, fieldTypes: input.fieldTypes)
        let sourceMetadata = try SourceDeclarationTypes.metadata(in: withGenerated, actionNamespace: header.actions,
            typeParameters: typeParameters, linked: shared, structOwner: declaration.name.sourceIdentifierName)
        input.sourceTypes = sourceMetadata
        input.linked = linked
        input.invariantLocation = invariantLocation
        input.armLocation = armLocation
        input.effectBinding = model.effectDeclaration != nil || model.processes.contains { $0.plan.waiting != nil } ? "outputs" : nil
        return ParsedModel(authored: model, declarations: declarations, typeName: model.typeName, members: withGenerated, header: header,
            effects: header.effects.map { $0 + "Requests" },
            sourceMetadata: sourceMetadata,
            sharedTypeNames: Set(shared.compactMap { $0.asProtocol(NamedDeclSyntax.self)?.name.text })
                .subtracting(memberList.compactMap { $0.decl.asProtocol(NamedDeclSyntax.self)?.name.text }),
            sharedDeclarations: shared, parsed: try ModelParser.parse(input))
    }

    private static func validateActionNamePlacement(in members: MemberBlockItemListSyntax, registeredAction: String?) throws {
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

    fileprivate static func verifiedModel(
        _ declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
        armLocation: ((Syntax, Syntax) -> String?)?,
        invariantLocation: ((Syntax) -> String?)?,
        ownPart: Bool = false, checked: Gate.DeclarationResult? = nil
    ) throws -> (model: MacroCompilation, source: ParsedModel, specification: LoweredModule) {
        try AuthoredSwiftSource.requireComplete(declaration)
        try ModelWordSyntax.rejectOldSpellings(in: declaration)
        guard let model = declaration.as(StructDeclSyntax.self) else { throw ModelMacroError.invalidHost }
        // The source driver has no macro callback. Preserve the same checked
        // identities and dependencies before normalizing throwing methods.
        let checked = checked ?? Gate.$linkedShared.withValue(linked.gateSourceTexts) {
            Gate.check(declaration: model)
        }
        // The attached macro stops at the same refusals.
        if let issue = checked.bodyErrors.first { throw SourceParseDiagnostic(message: issue.message, source: issue.node) }
        // The gate reads a typed `throws(SomeError)`, but the generated machine takes only the library's refusal so far.
        if let typed = Self.typedThrows(in: model) {
            throw SourceParseDiagnostic(message: Self.typedThrowsMessage, source: typed)
        }
        // This entry point returns one native program. The macro composes member
        // machines and the module gate resolves their declarations for export.
        // An own surface is already projected from the complete holder. Its checked
        // process may retain required link types absent from its stored fields.
        if !ownPart, let wired = try WiredSystemSyntax.read(model, checked: checked) {
            if let own = wired.own {
                _ = try verifiedModel(own.view, linked: linked, armLocation: armLocation, invariantLocation: invariantLocation,
                    ownPart: true, checked: own.storage)
            }
            throw SourceParseDiagnostic(message: "`CompiledModel` returns one native program. Check the composed system "
                + "through its generated `\(model.name.text).Machine`. For TLA+ export, use the module gate through "
                + "`swifttla-export`.", source: model.name)
        }
        let throwing = ThrowingActionSyntax(model)
        let normalized = throwing?.declaration ?? model
        func original(_ node: Syntax) -> Syntax { throwing?.original(of: node) ?? node }
        let locate: ((Syntax, Syntax) -> String?)? = armLocation.map { locate in
            { locate(original($0), original($1)) }
        }
        let read = try parsedModel(normalized, linked: linked, armLocation: locate,
            invariantLocation: invariantLocation.map { locate in { locate(original($0)) } },
            checked: checked, throwingMethods: throwing?.throwingMethods ?? [], ownPart: ownPart)
        let parsed = read.specification
        do {
            let compilation = try Pipeline.lower(parsed)
            // A stateless service can answer inputs or emit outputs. The own part
            // of a system can also act solely on its members.
            if !ownPart, parsed.variables.isEmpty, read.authored.actions.isEmpty,
               parsed.sourceAlgorithms.isEmpty, parsed.assumptions.isEmpty {
                throw ModelMacroError.emptyState
            }
            let resolver = read.sourceTypeResolver
            let program = try Pipeline.typedIR(compilation, types: resolver)
            return (try MacroCompilation(program: program,
                surface: surface(of: read, declaration: normalized, resolver: resolver, checked: checked,
                                 locate: locate, arms: armLocations(checked.processes, in: model, after: read.parsed.branchLocations,
                                     locate: armLocation),
                                 assertions: assertionLocations(checked.processes, in: model, locate: armLocation))), read, compilation)
        } catch let diagnostic as CompilationDiagnostic {
            var located = diagnostic
            located.sourceOffset = located.sourceOffset ?? read.parsed.declarationLocations.offset(for: located.path)
            throw located
        }
    }

    /// The authored source of each choice arm. The arms of the process turns follow those of the actions.
    private static func armLocations(
        _ processes: [SwiftTLACheckedModel.Model.Process], in model: StructDeclSyntax, after actions: [Int: String],
        locate: ((Syntax, Syntax) -> String?)?
    ) -> [Int: String] {
        let turns = processes.flatMap { $0.plan?.turns ?? [] }
        guard let locate, !turns.isEmpty else { return actions }
        var arms = actions
        var seen: Set<SourceSpan> = []
        // A turn's arms follow the actions' arms, each keyed by its place, so one without a location moves no other.
        let first = (actions.keys.max() ?? -1) + 1
        let keywords: [TokenKind] = [.keyword(.if), .keyword(.guard), .keyword(.else), .keyword(.case), .keyword(.default)]
        for (offset, arm) in turns.flatMap(\.choiceArms).filter({ seen.insert($0).inserted }).enumerated() {
            let start = AbsolutePosition(utf8Offset: model.position.utf8Offset + arm.utf8.lowerBound)
            let end = AbsolutePosition(utf8Offset: model.position.utf8Offset + arm.utf8.upperBound - 1)
            guard let token = model.token(at: start), token.positionAfterSkippingLeadingTrivia == start,
                  keywords.contains(token.tokenKind), let last = model.token(at: end),
                  let location = locate(Syntax(token), Syntax(last)) else { continue }
            arms[first + offset] = location
        }
        return arms
    }

    /// Where each assertion of the processes is: the opening parenthesis of its `assert` call, which is where the
    /// model's `assert` says it failed (`#line`, `#column`).
    private static func assertionLocations(
        _ processes: [SwiftTLACheckedModel.Model.Process], in model: StructDeclSyntax, locate: ((Syntax, Syntax) -> String?)?
    ) -> [SourceSpan: String] {
        guard let locate else { return [:] }
        var locations: [SourceSpan: String] = [:]
        for site in processes.flatMap({ $0.plan?.assertionSites ?? [] }) where locations[site] == nil {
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

    /// The methods of `declaration` that make no request (`AuthoredStruct.quietSteps`): no method of the struct that the
    /// method's body names, directly or through other methods, says `outputs`, the method itself included. Methods that
    /// share a name count as one. A struct that holds a member has none: a call of the member can make a request.
    static func quietMethods(of declaration: some DeclGroupSyntax) -> Set<String> {
        let members = declaration.memberBlock.members
        let holdsMember = members.contains { item in
            item.decl.as(VariableDeclSyntax.self)?.attributes.contains { attribute in
                guard let name = attribute.as(AttributeSyntax.self)?.attributeName.trimmedDescription else { return false }
                return name == "Owned" || name == "Linked"
            } == true
        }
        guard !holdsMember else { return [] }
        let methods = Dictionary(grouping: members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }) { $0.name.text }
        // For each method name: whether a body under it says `outputs`, and the struct's methods its bodies name.
        var speaks: Set<String> = [], calls: [String: Set<String>] = [:]
        for (name, bodies) in methods {
            for function in bodies {
                guard let body = function.body else { speaks.insert(name); continue }
                for token in body.tokens(viewMode: .sourceAccurate) {
                    guard case .identifier(let text) = token.tokenKind else { continue }
                    if text == "outputs" { speaks.insert(name) }
                    if methods[text] != nil { calls[name, default: []].insert(text) }
                }
            }
        }
        // A method is quiet when no method it reaches, itself included, says `outputs`.
        return Set(methods.keys.filter { name in
            var reached: Set<String> = [name], pending = [name]
            while let next = pending.popLast() {
                for callee in calls[next] ?? [] where reached.insert(callee).inserted { pending.append(callee) }
            }
            return reached.isDisjoint(with: speaks)
        })
    }

    /// The facts the generated Swift takes from the model's source, all read from the parse.
    private static func surface(
        of read: ParsedModel, declaration: some DeclGroupSyntax, resolver: SourceTypeResolver,
        checked: Gate.DeclarationResult,
        locate: ((Syntax, Syntax) -> String?)?, arms: [Int: String], assertions: [SourceSpan: String]
    ) -> GeneratedSurface {
        let facts = read.parsed, metadata = read.sourceMetadata
        var surface = GeneratedSurface(typeName: read.typeName)
        surface.implementationDependencies = facts.reachedLibrarySources
        // The resolver already followed these type references transitively.
        for shared in read.sharedDeclarations {
            if let name = shared.asProtocol(NamedDeclSyntax.self)?.name.text {
                surface.implementationDependencies?["type:" + name] = shared.trimmedDescription
            } else {
                surface.implementationDependencies = nil
            }
        }
        surface.namespace = declaration.is(EnumDeclSyntax.self) || isStructModel(declaration)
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
        for action in authored.actions {
            guard let input = action.input, let sent = read.parsed.declarationLocations.sentByHolder[action.swiftName] else { continue }
            surface.authoredStruct?.actions[input.name.unescapedSwift]?.sentByHolder = Set(sent)
            surface.authoredStruct?.sentByHolder += sent.map { "`\(action.swiftName)`'s `\(action.parameters[$0].name)`" }
        }
        // Which of the author's steps run in place on the struct, as the gate read them.
        let (inPlaceSteps, pickingSteps, stillSteps) = (checked.inPlaceSteps, checked.pickingSteps, checked.stillSteps)
        surface.authoredStruct?.inPlaceSteps = inPlaceSteps.intersection(authored.actions.map(\.function.name.sourceIdentifierName))
        surface.authoredStruct?.pickingSteps = pickingSteps.intersection(authored.actions.map(\.function.name.sourceIdentifierName))
        surface.authoredStruct?.choosingInputs = checked.choosingInputs ?? Set(authored.actions.map(\.function.name.sourceIdentifierName))
        surface.authoredStruct?.quietSteps = quietMethods(of: declaration)
        surface.authoredStruct?.stillSteps = stillSteps.intersection(
            authored.actions.map(\.function.name.sourceIdentifierName))
        surface.authoredStruct?.writtenFields = checked.writtenFields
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
        surface.invariantLocations = facts.invariantLocations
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
        let declaration = try AuthoredSwiftSource.complete(original)
        try ModelSourceCompiler.requireStructAuthoring(declaration)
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
        let verified = try ModelSourceCompiler.verifiedModel(declaration.detached,
            linked: LinkedDeclarations(linked),
            armLocation: { location(from: $0, through: $1) },
            invariantLocation: { location(from: $0, through: $0) })
        compilation = verified.model
        parsedSpecification = verified.source.specification
        specification = verified.specification
        let sourceHost = Self.typePath(containing: Syntax(original))
        sourceMachinePath = sourceHost + String(verified.model.machineTypeName.dropFirst(verified.model.typeName.count))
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
    package static func typedThrows(in model: StructDeclSyntax) -> TypeSyntax? {
        for member in model.memberBlock.members {
            if let clause = member.decl.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.throwsClause,
               !SourceDeclarationTypes.throwsRefusal(clause) { return clause.type }
        }
        return nil
    }
}
