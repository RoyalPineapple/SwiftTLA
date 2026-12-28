import SwiftOperators
import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLACompilerStack

/// Checks all model declarations in a target before export.
///
/// Swift source goes in. For each `@TLAModel` struct, either a checked `Model` comes out or one
/// or more diagnostics do, each at the authored code it is about. The attached macro shares
/// declaration checks, while the build plugin also sees sibling files and library sources.
public enum Gate {
    public struct Result: Sendable {
        public var models: [Model] { declarations.map(\.model) }
        package let declarations: [(model: Model, record: Record)]
        /// Includes checked clients with open requirements. They participate in a
        /// composed export even though they have no standalone exported model.
        package let memberRecords: [Record]
        public let diagnostics: [Diagnostic]
        /// Checked operation effects by bound model.
        package var effects: [String: OperationEffects] = [:]
        /// Only selected operations of resolved members cross the attached-macro boundary.
        var enabledMembers: [String: [EnabledSite]] = [:]
        /// What the accepted models will do that their authors may not mean. A warning refuses nothing.
        public var warnings: [Diagnostic] = []
    }

    /// `values` gives a setting its value for this export, by name, as Swift text (`"3"`,
    /// `"[.a, .b]"`). How values are passed is provisional; nothing else depends on it.
    /// `copies` bounds each property that holds copies of a member, by name, as `#check` does.
    public static func check(source: String, file: String, values: [String: String] = [:], copies: [String: Int] = [:]) -> Result {
        check(sources: [(file, source)], values: values, copies: copies)
    }

    /// Resolve file-level declarations in the target before reading any model body. The models declared in
    /// `unread` files are left unread (`KnownGaps`), but the module-wide rules still read those files.
    public static func check(
        sources: [(file: String, source: String)], values: [String: String] = [:],
        copies: [String: Int] = [:], libraries: [String: [(file: String, source: String)]] = [:],
        unread: Set<String> = []
    ) -> Result {
        CompilerStack.run {
            read(trees: sources.map { ($0.file, parse($0.source)) }, values: values, copies: copies, libraries: libraries, unread: unread)
        }
    }

    /// The engine generator already has the parsed target. Use the same dependency order,
    /// reader and closed-world diagnostics as a module check. An absent dependency proves nothing.
    package static func engineDeclarations(
        in files: [(file: String, tree: SourceFileSyntax)]
    ) -> (diagnostics: [Diagnostic], declarations: [String: DeclarationResult]) {
        CompilerStack.run {
            var owners: [SourceSpan: DeclarationResult] = [:]
            let result = read(trees: files, values: [:], copies: [:], libraries: [:], unread: []) { model, checked in
                var owner = checked
                owner.inputCommitments = inputCommitments(model)
                owners[model.span] = owner
            }
            guard result.diagnostics.isEmpty else { return (result.diagnostics, [:]) }
            // EngineTarget enforces one top-level model per file. Do not select a nested model by name.
            var accepted: [String: DeclarationResult] = [:]
            for (model, _) in result.declarations {
                accepted[model.span.file] = owners[model.span]
            }
            return ([], accepted)
        }
    }

    static func parse(_ source: String) -> SourceFileSyntax {
        CompilerStack.run(required: CompilerStack.parserStack) {
            var parser = Parser(source, maximumNestingLevel: CompilerStack.maximumNestingLevel)
            return SourceFileSyntax.parse(from: &parser)
        }
    }

    private static func read(
        trees inputs: [(file: String, tree: SourceFileSyntax)], values: [String: String],
        copies: [String: Int], libraries: [String: [(file: String, source: String)]], unread: Set<String>,
        accepted: ((Model, DeclarationResult) -> Void)? = nil
    ) -> Result {
        var trees: [(file: String, tree: SourceFileSyntax)] = []
        var locations: [String: SourceLocationConverter] = [:]
        var files: [SyntaxIdentifier: String] = [:]
        for library in LibraryReader.standard {
            let path = "SwiftTLAStandardLibraries/" + library.name.text + ".swift"
            files[library.root.id] = path
            locations[path] = SourceLocationConverter(fileName: path, tree: library.root)
        }
        var shared: [EnumDeclSyntax] = []
        var plain: [StructDeclSyntax] = []
        var diagnostics: [Diagnostic] = []
        var warnings: [Diagnostic] = []
        // A dependency can supply @TLALibrary functions and @TLAShared enums and records.
        // An import cannot make a replacement for a standard operation visible to the gate.
        var external: [String: (libraries: [EnumDeclSyntax], types: SharedTypes)] = [:]
        var macros = ModelMacros()
        for (module, inputs) in libraries.sorted(by: { $0.key < $1.key }) {
            var declarations: [EnumDeclSyntax] = []
            var types: [DeclSyntax] = []
            var valid = true
            for (file, source) in inputs {
                let parsed = parse(source)
                let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
                macros.registerPlugins(in: tree, module: module)
                locations[file] = SourceLocationConverter(fileName: file, tree: tree)
                files[tree.id] = file
                var world = ClosedWorld(file: file, hasModel: true)
                world.scan(tree)
                if !world.refusals.isEmpty || tree.hasError { valid = false }
                for statement in tree.statements {
                    if statement.item.is(ImportDeclSyntax.self) { continue }
                    if let item = statement.item.as(StructDeclSyntax.self), item.attributes.has(Vocabulary.shared),
                        item.attributes.unknown(besides: [Vocabulary.shared]).isEmpty,
                        item.memberBlock.members.allSatisfy({ $0.decl.as(VariableDeclSyntax.self)?.attributes.isEmpty == true }) {
                        types.append(DeclSyntax(item))
                    } else if let item = statement.item.as(EnumDeclSyntax.self) {
                        if item.attributes.has(Vocabulary.shared) && !item.attributes.has(Vocabulary.library) {
                            types.append(DeclSyntax(item))
                        } else if item.attributes.has(Vocabulary.library) && !item.attributes.has(Vocabulary.shared) {
                            declarations.append(item)
                        } else { valid = false }
                    } else { valid = false }
                }
            }
            // Check every shared type, even if the model never mentions it.
            if valid, !declarations.isEmpty || !types.isEmpty, let checked = SharedTypes(module: module, declarations: types) {
                external[module] = (declarations, checked)
            }
        }
        var imported: [String: [String]] = [:]
        for (file, parsed) in inputs {
            let folded = OperatorTable.standardOperators.foldAll(parsed) { _ in }
            let tree = folded.as(SourceFileSyntax.self) ?? parsed
            let converter = SourceLocationConverter(fileName: file, tree: tree)
            trees.append((file, tree))
            locations[file] = converter
            files[tree.id] = file
            macros.registerMacros(in: tree)
        }
        // A model is read after the models it holds, so it can carry their reading in. Models
        // are reported in the order written.
        var waiting: [(file: String, declaration: StructDeclSyntax, record: Record)] = []
        // The unqualified names in a nested model are visible only inside its owner.
        var owners: [SyntaxIdentifier: SyntaxIdentifier] = [:]
        var scopes: [SyntaxIdentifier?: [String: SyntaxIdentifier]] = [:]
        // A `private` or `fileprivate` declaration at the top of a file is visible only in that file, and two files
        // may each declare one under the same name.
        var fileScopes: [String: [String: SyntaxIdentifier]] = [:]
        var modelIDs: Set<SyntaxIdentifier> = []
        func collect(_ item: DeclSyntax, file: String, enclosing: [String] = [], owner: SyntaxIdentifier? = nil) {
            let name: String
            let members: MemberBlockItemListSyntax
            if let declaration = item.as(StructDeclSyntax.self), modelAttribute(in: declaration, names: macros.names) != nil {
                modelIDs.insert(item.id)
                waiting.append((file, declaration, Record(declaration, file: file, enclosing: enclosing)))
                name = declaration.name.text
                members = declaration.memberBlock.members
            } else if let space = item.as(EnumDeclSyntax.self), space.attributes.isEmpty,
                space.genericParameterClause == nil, space.inheritanceClause == nil,
                space.memberBlock.members.allSatisfy({ $0.decl.is(EnumDeclSyntax.self) || $0.decl.is(StructDeclSyntax.self) }) {
                // A namespace only qualifies names. It is not a model that can write a child's fields.
                name = space.name.text
                members = space.memberBlock.members
            } else { return }
            owners[item.id] = owner
            let modifiers = item.asProtocol(WithModifiersSyntax.self)?.modifiers ?? []
            if owner == nil, modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }) {
                fileScopes[file, default: [:]][name] = item.id
            } else {
                scopes[owner, default: [:]][name] = item.id
            }
            for child in members {
                collect(child.decl, file: file, enclosing: enclosing + [name], owner: item.id)
            }
        }
        let moduleNames = trees.reduce(into: [String: [TypeSyntax]]()) { names, file in
            names.merge(ClosedWorld.names(in: file.tree)) { $0 + $1 }
        }
        let compared = ClosedWorld.compared(in: trees.map(\.tree), modelNames: macros.names)
        let exportsUnread = trees.contains { file in
            ClosedWorld.unreadImports(in: file.tree, read: Set(external.keys)).contains { declaration in
                declaration.attributes.contains { $0.as(AttributeSyntax.self).flatMap(attributeName) == "_exported" }
            }
        }
        for (file, tree) in trees {
            shared += tree.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            let structs = tree.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            plain += structs.filter { modelAttribute(in: $0, names: macros.names) == nil }
            let start = waiting.count
            for item in tree.statements {
                if let declaration = item.item.as(DeclSyntax.self) { collect(declaration, file: file) }
            }
            var world = ClosedWorld(file: file, hasModel: waiting.count > start)
            world.modelNames = macros.names
            world.moduleNames = moduleNames
            world.compared = compared
            world.exportsUnreadModule = exportsUnread
            let imports = Set(tree.statements.compactMap { $0.item.as(ImportDeclSyntax.self)?.path.trimmedDescription })
            world.libraries = imports.intersection(external.keys)
            imported[file] = world.libraries.sorted()
            world.scan(tree, models: modelIDs)
            diagnostics += world.refusals.map { Diagnostic($0, locations[file]) }
        }
        guard diagnostics.isEmpty else { return Result(declarations: [], memberRecords: [], diagnostics: diagnostics) }
        waiting.removeAll { unread.contains($0.file) }
        let order = waiting.map { ($0.declaration.id, $0.record) }
        var read: [SyntaxIdentifier: Model] = [:]
        var members: [SyntaxIdentifier: Member] = [:]
        var effects: [SyntaxIdentifier: OperationEffects] = [:]
        var dependencies: [SyntaxIdentifier: [String: SyntaxIdentifier]] = [:]
        for (file, declaration, _) in waiting {
            for name in heldTypes(declaration) {
                let path = name.split(separator: ".").map(String.init)
                guard let first = path.first else { continue }
                var scope: SyntaxIdentifier? = declaration.id
                while let id = scope, scopes[id]?[first] == nil { scope = owners[id] }
                var target = scope == nil ? fileScopes[file]?[first] ?? scopes[nil]?[first] : scopes[scope]?[first]
                for part in path.dropFirst() { target = target.flatMap { scopes[$0]?[part] } }
                dependencies[declaration.id, default: [:]][name] = target
            }
        }
        while !waiting.isEmpty {
            let pending = Set(waiting.map(\.declaration.id))
            // A cycle has no ready model. Read the remaining declarations to diagnose each unresolved reference.
            var ready = waiting.filter { pending.isDisjoint(with: dependencies[$0.declaration.id, default: [:]].values) }
            if ready.isEmpty { ready = waiting }
            for (file, declaration, _) in ready {
                let visible = (imported[file] ?? []).compactMap { external[$0] }
                var reader = ModelReader(file: file, shared: shared + visible.flatMap(\.libraries), sharedStructs: plain)
                reader.imports = visible.map(\.types)
                reader.modelNames = macros.names
                reader.declarationFiles = files
                reader.values = values
                reader.copies = copies
                for (name, id) in dependencies[declaration.id, default: [:]] {
                    reader.members[name] = members[id]
                    reader.targets[name] = read[id]
                }
                let header: ModelHeader
                do { header = try modelHeader(declaration, names: macros.names) } catch {
                    let refusal = ExprReader(file: file).refuse(error.source, error.message)
                    diagnostics.append(Diagnostic(refusal, locations[file]))
                    continue
                }
                let nested = owners[declaration.id].map(modelIDs.contains) ?? false
                let (issues, _, receivers) = authoring(in: declaration, nestedInModel: nested, modelNames: macros.names)
                for issue in issues {
                    let refusal = ExprReader(file: file).refuse(issue.node, issue.message)
                    diagnostics.append(Diagnostic(refusal, locations[file]))
                }
                if issues.isEmpty, let result = reader.read(declaration, header: header) {
                    if result.member.requirements.isEmpty { read[declaration.id] = result.model }
                    effects[declaration.id] = result.effects
                    members[declaration.id] = result.member
                    if let accepted, reader.refusals.isEmpty, result.member.requirements.isEmpty {
                        let held = dependencies[declaration.id, default: [:]].values
                        if !nested, held.allSatisfy({ read[$0] != nil }) {
                            var checked = DeclarationResult(header: header, model: result.model, claimIndices: result.claimIndices,
                                processes: reader.resolvedProcesses, receivers: receivers, procedureNames: reader.procedureNames,
                                stepResults: reader.stepResults, implicitSteps: reader.implicitSteps,
                                linkedCalls: reader.linkedCalls, diagnostics: [], unresolved: [])
                            checked.bindSites(of: result.member, local: reader.resolvedSites)
                            checked.libraryBodies = reader.libraryBodies
                            checked.serviceSteps = reader.serviceSteps
                            checked.effects = result.effects
                            accepted(result.model, checked)
                        }
                    }
                }
                diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]) }
                warnings += reader.warnings.map { Diagnostic($0, locations[$0.span.file], severity: .warning) }
            }
            let finished = Set(ready.map(\.declaration.id))
            waiting.removeAll { finished.contains($0.declaration.id) }
        }
        // A value only a holder sends needs a holder: a model no model of the module holds says its values with `@In`.
        let held = Set(dependencies.values.flatMap(\.values))
        for (id, _) in order where !held.contains(id) {
            guard let model = read[id], model.checkedOnlyInHolder else { continue }
            for parameter in model.actions.flatMap(\.parameters) where parameter.domain == .sentByHolder {
                let refusal = Refusal(message: missingDomain(parameter.name.swift), span: parameter.span)
                diagnostics.append(Diagnostic(refusal, locations[parameter.span.file]))
            }
            read[id] = nil
        }
        let declarations = order.compactMap { id, record in read[id].map { ($0, record) } }
        let records = order.compactMap { id, record in members[id].map { _ in record } }
        var result = Result(declarations: declarations, memberRecords: records, diagnostics: diagnostics, warnings: warnings)
        for (key, records) in Dictionary(grouping: order, by: { $0.1.key }) {
            guard records.count == 1, let (id, _) = records.first else { continue }
            result.effects[key] = effects[id]
            if let member = members[id], !member.enabledSites.isEmpty {
                result.enabledMembers[key] = member.queriedSites
                    .filter { !$0.site.path.isEmpty }
            }
        }
        return result
    }
}

/// A refusal shown to the author.
public struct Diagnostic: Sendable, Equatable, CustomStringConvertible {
    /// A refusal is an error: the model is left out. A warning keeps the model and says what it will do that the
    /// author may not mean.
    public enum Severity: String, Sendable {
        case error, warning
    }

    public let message: String
    public let span: SourceSpan
    public let line: Int
    public let column: Int
    public let severity: Severity

    /// Line and column are 0 when the gate holds no converter for the refusal's file.
    init(_ refusal: Refusal, _ locations: SourceLocationConverter?, severity: Severity = .error) {
        message = refusal.message
        span = refusal.span
        self.severity = severity
        let location = locations?.location(for: AbsolutePosition(utf8Offset: refusal.span.utf8.lowerBound))
        line = location?.line ?? 0
        column = location?.column ?? 0
    }

    public var description: String { "\(span.file):\(line):\(column): \(severity.rawValue): \(message)" }
}

/// Why a piece of Swift is outside the subset, and where it is.
struct Refusal: Error {
    let message: String
    let span: SourceSpan
    /// Whether a sibling declaration can affect this refusal.
    enum Evidence { case unresolved, missingName, writeOrder }
    var evidence: Evidence = .unresolved
}

extension Gate {
    static func missingDomain(_ name: String) -> String {
        "Say which values `\(name)` can take with `@In(...)`."
    }

    /// Identify a replaced source file without resolving its sibling declarations.
    package static func declares(_ name: String, in source: String) -> Bool {
        parse(source).statements.contains { item in
            item.item.as(StructDeclSyntax.self)?.name.text == name
        }
    }

    /// A client loading one declaration at a time can ask for its sibling sources
    /// before checking those files together. The gate resolves the names in context.
    package static func dependencies(in source: String) -> Set<String> {
        var names: Set<String> = []
        func collect(_ declaration: StructDeclSyntax) {
            names.formUnion(heldTypes(declaration))
            for member in declaration.memberBlock.members {
                if let child = member.decl.as(StructDeclSyntax.self) { collect(child) }
            }
        }
        for item in parse(source).statements {
            if let declaration = item.item.as(StructDeclSyntax.self) { collect(declaration) }
        }
        return names
    }

    /// The type names of a model's `@Owned` and `@Linked` members, as their starting values name
    /// them, and of the models its refinements return.
    package static func heldTypes(_ declaration: StructDeclSyntax) -> Set<String> {
        var result: Set<String> = []
        for member in declaration.memberBlock.members {
            if let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.has(Vocabulary.refinement),
                let resultType = variable.bindings.first?.typeAnnotation?.type, let type = refinementTarget(resultType) {
                result.insert(type)
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                variable.attributes.has(Vocabulary.owned) || variable.attributes.has(Vocabulary.linked),
                let binding = variable.bindings.first else { continue }
            if let dictionary = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self) {
                result.insert(dictionary.value.trimmedDescription)
                continue
            }
            if let annotation = binding.typeAnnotation?.type, binding.initializer == nil {
                result.insert(annotation.trimmedDescription)
                continue
            }
            guard let made = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                let type = made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text else { continue }
            result.insert(type)
        }
        return result
    }
}
