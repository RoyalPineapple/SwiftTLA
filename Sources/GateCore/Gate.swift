import SwiftOperators
import SwiftParser
import SwiftSyntax
import SwiftDiagnostics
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
        package struct StoredFamily: Sendable {
            package let role: String
            package let shape: ModelType.Enumeration
            package let needsHash: Bool
        }
        package struct Binding: Sendable {
            /// Source spellings for typed Swift calls. Only owner supplies the checked behavior.
            package let declaration: StructDeclSyntax
            package let suppliedRoles: [String: SuppliedRole]
            /// Only settings supplied by an enclosing initializer carry a role path.
            package let settingPaths: [Int: [String]]
            package let alias: Record
            package let template: Record
            package let module: String
            package let parameters: [String]
            package let receivers: [Record]
            /// Canonical Swift names for the type equalities on a payload-only template.
            package let payloads: [String]
            package let stored: [[StoredFamily]]
            package let owner: DeclarationResult
        }
        package var bindings: [Binding] = []

        /// Native extension input for a model that needed declarations outside its file's module.
        package struct ImportedModel: Sendable {
            package let file: String
            package let declaration: StructDeclSyntax
            package let record: Record
            package let owner: DeclarationResult
            package let modules: [String]
        }
        package var importedModels: [ImportedModel] = []
        package var siblingFiles: [SourceFileSyntax] = []
        package var importedFiles: [String: [SourceFileSyntax]] = [:]
        /// A witness belongs to the local receiver, independent of how many
        /// aliases hold it or the parameter under which it is held.
        package var storedFamilies: [(type: String, family: StoredFamily, access: String)] {
            var seen: Set<String> = []
            var result: [(String, StoredFamily, String)] = []
            for binding in bindings.sorted(by: { $0.alias.key < $1.alias.key }) {
                for (receiver, families) in zip(binding.receivers, binding.stored) {
                    for family in families where seen.insert(receiver.key + "." + family.role).inserted {
                        result.append((receiver.name + "." + family.role, family, receiver.witnessAccess))
                    }
                }
            }
            return result
        }
        public let diagnostics: [Diagnostic]
        /// Checked operation effects by bound model.
        package var effects: [String: OperationEffects] = [:]
        var publicationCounts: [String: [PublicationCount]] = [:]
        /// Only selected operations of resolved members cross the attached-macro boundary.
        var memberSettings: [String: [MemberSettings]] = [:]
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

    /// Resolve every declaration in the target before reading model bodies.
    public static func check(
        sources: [(file: String, source: String)], values: [String: String] = [:],
        copies: [String: Int] = [:], libraries: [String: [(file: String, source: String)]] = [:],
        attachedImports: [DeclSyntax]? = nil
    ) -> Result {
        CompilerStack.run {
            let trees = sources.map { ($0.file, parse($0.source)) }
            var imports = libraries
            if trees.contains(where: { _, tree in
                tree.statements.contains {
                    guard let alias = $0.item.as(TypeAliasDeclSyntax.self),
                          let type = TemplateReference(alias.initializer.value) else { return false }
                    return type.arguments != nil && (type.module == nil || type.module == "SwiftTLA")
                }
            }) {
                imports["SwiftTLA"] = runtimeDeclarations
            }
            return read(trees: trees, values: values, copies: copies, libraries: imports, attachedImports: attachedImports)
        }
    }

    /// The runtime cannot depend on the macro target. Supply the original files to
    /// the same import reader as any other module, including in a relocated exporter.
    private static let runtimeDeclarations: [(file: String, source: String)] = [
        ("AdmissionRules.swift", PackageResources.AdmissionRules_swift),
        ("Continuations.swift", PackageResources.Continuations_swift),
        ("Driver.swift", PackageResources.Driver_swift),
        ("LeasePool.swift", PackageResources.LeasePool_swift),
        ("Mailbox.swift", PackageResources.Mailbox_swift)
    ].map { ("SwiftTLA/" + $0.0, String(decoding: $0.1, as: UTF8.self)) }

    /// The engine generator already has the parsed target. Use the same dependency order,
    /// reader and closed-world diagnostics as a module check. An absent dependency proves nothing.
    package static func engineDeclarations(
        in files: [(file: String, tree: SourceFileSyntax)]
    ) -> (diagnostics: [Diagnostic], declarations: [String: DeclarationResult]) {
        CompilerStack.run {
            // EngineTarget permits one top-level model per file. A template contributes
            // only its declaration header until a client supplies the concrete roles.
            var accepted: [String: DeclarationResult] = [:]
            let result = read(trees: files, values: [:], copies: [:], libraries: [:]) { file, checked in
                accepted[file] = checked
            }
            guard result.diagnostics.isEmpty else { return (result.diagnostics, [:]) }
            return ([], accepted)
        }
    }

    /// One model of a whole source file, read as the SwiftTLAGate plugin reads the target: every sibling
    /// declaration is in scope. The result refers to the file's own tree and offsets. A refusal anywhere in
    /// the file comes back instead, so a caller reports the refusal the plugin would.
    package static func checkedDeclaration(
        named name: String, in tree: SourceFileSyntax, file: String, linked: [String] = []
    ) -> (diagnostics: [Diagnostic], declaration: DeclarationResult?) {
        CompilerStack.run {
            var found: DeclarationResult?
            // Linked libraries are the target's own declarations to the macro, so the whole read sees them the same way.
            let libraries = linked.enumerated().map { ("Linked\($0.offset).swift", parse($0.element)) }
            let result = read(trees: [(file, tree)] + libraries, values: [:], copies: [:], libraries: [:]) { _, checked in
                if checked.header?.name.swift == name { found = checked }
            }
            return (result.diagnostics, result.diagnostics.isEmpty ? found : nil)
        }
    }

    /// The name of the library `checkedDeclaration` read from `file`, one of its `linked` texts.
    package static func libraryName(in file: String, linked: [String]) -> String? {
        guard file.hasPrefix("Linked"), file.hasSuffix(".swift"),
              let index = Int(file.dropFirst("Linked".count).dropLast(".swift".count)), linked.indices.contains(index)
        else { return nil }
        return parse(linked[index]).statements.first?.item.as(EnumDeclSyntax.self)?.name.text
    }

    static func parse(_ source: String) -> SourceFileSyntax {
        CompilerStack.run(required: CompilerStack.parserStack) {
            var parser = Parser(source, maximumNestingLevel: CompilerStack.maximumNestingLevel)
            return SourceFileSyntax.parse(from: &parser)
        }
    }

    /// Swift also permits a generic reference qualified by its declaring module.
    private struct TemplateReference {
        let module: String?
        let name: String
        let arguments: GenericArgumentListSyntax?

        init?(_ type: TypeSyntax) {
            if let simple = type.as(IdentifierTypeSyntax.self) {
                module = nil
                name = simple.name.text
                arguments = simple.genericArgumentClause?.arguments
            } else if let qualified = type.as(MemberTypeSyntax.self),
                      let base = qualified.baseType.as(IdentifierTypeSyntax.self), base.genericArgumentClause == nil {
                module = base.name.text
                name = qualified.name.text
                arguments = qualified.genericArgumentClause?.arguments
            } else { return nil }
        }
    }

    private static func read(
        trees inputs: [(file: String, tree: SourceFileSyntax)], values: [String: String],
        copies: [String: Int], libraries: [String: [(file: String, source: String)]],
        accepted: ((String, DeclarationResult) -> Void)? = nil, attachedImports: [DeclSyntax]? = nil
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
        var libraryFiles: [String: [SourceFileSyntax]] = [:]
        var libraryModules: [SyntaxIdentifier: String] = [:]
        var external: [String: (libraries: [EnumDeclSyntax], types: SharedTypes)] = [:]
        // Retain the checked header with its original syntax. Each alias gets a
        // value copy of the header so its formal name cannot leak into a sibling.
        typealias Template = ModelReader.Template
        var templates: [String: [String: Template]] = [:]
        var templateModules: [String: Set<String>] = [:]
        var rejected: [String: [String: [Diagnostic]]] = [:]
        var exportedModels: [String: Set<String>] = [:]
        for (module, inputs) in libraries.sorted(by: { $0.key < $1.key }) {
            var declarations: [EnumDeclSyntax] = []
            var types: [DeclSyntax] = []
            var holders: [String: Template] = [:]
            var valid = true
            for (file, source) in inputs {
                let parsed = parse(source)
                libraryFiles[module, default: []].append(parsed)
                let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
                locations[file] = SourceLocationConverter(fileName: file, tree: tree)
                files[tree.id] = file
                var world = ClosedWorld(file: file, hasModel: true)
                let models = tree.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.filter {
                    modelAttribute(in: $0) != nil
                }
                world.scan(tree, models: Set(models.map(\.id)))
                if !world.refusals.isEmpty || tree.hasError { valid = false }
                for statement in tree.statements {
                    if statement.item.is(ImportDeclSyntax.self) { continue }
                    if let item = statement.item.as(StructDeclSyntax.self), modelAttribute(in: item) != nil {
                        let name = item.name.text
                        guard let header = try? modelHeader(item) else {
                            if item.genericParameterClause != nil { templateModules[name, default: []].insert(module) }
                            valid = false
                            continue
                        }
                        let checks = authoring(in: item, nestedInModel: false, parameters: header.parameters)
                        guard checks.issues.isEmpty else {
                            if header.parameters.isTemplate {
                                templateModules[name, default: []].insert(module)
                                rejected[module, default: [:]][name] = checks.issues.map {
                                    Diagnostic(ExprReader(file: file).refuse($0.node, authored($0)), locations[file])
                                }
                            } else { valid = false }
                            continue
                        }
                        // Ordinary sibling models are checked by their own target. They make
                        // no names available here and cannot be rebound as templates.
                        guard header.parameters.isTemplate else {
                            if item.modifiers.contains(where: { ["public", "package"].contains($0.name.text) }) {
                                exportedModels[module, default: []].insert(name)
                            }
                            continue
                        }
                        templateModules[name, default: []].insert(module)
                        guard item.modifiers.contains(where: { $0.name.text == "public" }) else { continue }
                        guard holders[name] == nil else { valid = false; continue }
                        holders[name] = (item, header, checks.receivers)
                    } else if let item = statement.item.as(StructDeclSyntax.self), item.attributes.has(Vocabulary.shared),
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
            // A rejected template still identifies its module for diagnostics at a binding.
            if valid, !declarations.isEmpty || !types.isEmpty || !holders.isEmpty || rejected[module] != nil,
               let checked = SharedTypes(module: module, declarations: types) {
                external[module] = (declarations, checked)
                for library in declarations { libraryModules[library.root.id] = module }
                templates[module] = holders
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
            if let declaration = item.as(StructDeclSyntax.self), modelAttribute(in: declaration) != nil {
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
        let lookup = ClosedWorld.lookup(in: trees.map(\.tree))
        let exportsUnread = trees.contains { file in
            ClosedWorld.unreadImports(in: file.tree, read: Set(external.keys)).contains { declaration in
                declaration.attributes.contains { $0.as(AttributeSyntax.self).flatMap(attributeName) == "_exported" }
            }
        }
        for (file, tree) in trees {
            shared += tree.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            let structs = tree.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            plain += structs.filter { modelAttribute(in: $0) == nil }
            let start = waiting.count
            for item in tree.statements {
                if let declaration = item.item.as(DeclSyntax.self) { collect(declaration, file: file) }
            }
            let namesHolder = tree.statements.contains { statement in
                guard let alias = statement.item.as(TypeAliasDeclSyntax.self),
                      let type = TemplateReference(alias.initializer.value) else { return false }
                return templateModules[type.name] != nil
            }
            var world = ClosedWorld(file: file, hasModel: waiting.count > start || namesHolder)
            world.moduleNames = moduleNames
            world.lookup = lookup
            world.exportsUnreadModule = exportsUnread
            let imports = Set(tree.statements.compactMap { $0.item.as(ImportDeclSyntax.self)?.path.trimmedDescription })
            world.libraries = imports.intersection(external.keys)
            imported[file] = world.libraries.sorted()
            world.scan(tree, models: modelIDs)
            diagnostics += world.refusals.map { Diagnostic($0, locations[file]) }
        }
        guard diagnostics.isEmpty else { return Result(declarations: [], memberRecords: [], diagnostics: diagnostics) }
        // Standalone templates are indexed by declaration. A closed alias alone is executable.
        let order = waiting.map { ($0.declaration.id, $0.record) }
        var read: [SyntaxIdentifier: Model] = [:]
        var importedModels: [SyntaxIdentifier: Result.ImportedModel] = [:]
        var members: [SyntaxIdentifier: Member] = [:]
        var effects: [SyntaxIdentifier: OperationEffects] = [:]
        var dependencies: [SyntaxIdentifier: [String: SyntaxIdentifier]] = [:]
        var headers: [SyntaxIdentifier: ModelHeader] = [:]
        // The binding and its consumers live in the same dependency order.
        // Names are visible here; a body is read only after its receivers.
        var aliases: [(file: String, alias: TypeAliasDeclSyntax, type: TemplateReference, modules: Set<String>)] = []
        for (file, tree) in trees {
            for statement in tree.statements {
                guard let alias = statement.item.as(TypeAliasDeclSyntax.self),
                      let type = TemplateReference(alias.initializer.value),
                      let modules = templateModules[type.name] else { continue }
                if let module = type.module, !modules.contains(module), !libraries.keys.contains(module) { continue }
                aliases.append((file, alias, type, modules))
                if scopes[nil]?[alias.name.text] == nil { scopes[nil, default: [:]][alias.name.text] = alias.id }
                guard let arguments = type.arguments else { continue }
                for argument in arguments {
                    guard case .type(let syntax) = argument.argument, let concrete = syntax.as(IdentifierTypeSyntax.self),
                          let id = scopes[nil]?[concrete.name.text] else { continue }
                    dependencies[alias.id, default: [:]][concrete.name.text] = id
                }
            }
        }
        for (file, declaration, _) in waiting {
            do {
                headers[declaration.id] = try modelHeader(declaration)
            } catch {
                let refusal = ExprReader(file: file).refuse(error.source, error.reason)
                diagnostics.append(Diagnostic(refusal, locations[file]))
                continue
            }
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
        var specializations: [(model: Model, record: Record)] = []
        let identities = Dictionary(uniqueKeysWithValues: order)
        var bindings: [Result.Binding] = []
        var serviceClients: Set<SyntaxIdentifier> = []
        var held = Set(dependencies.values.flatMap { $0.values })
        while !waiting.isEmpty || !aliases.isEmpty {
            let pending = Set(waiting.map(\.declaration.id)).union(aliases.map(\.alias.id))
            func canRead(_ id: SyntaxIdentifier) -> Bool {
                pending.isDisjoint(with: dependencies[id, default: [:]].values)
            }
            var ready = waiting.filter { canRead($0.declaration.id) }
            var selected = aliases.filter { canRead($0.alias.id) }
            if ready.isEmpty && selected.isEmpty {
                // A cycle has no ready definition. Diagnose unresolved references once.
                ready = waiting
                selected = aliases
            }
            for (file, declaration, record) in ready {
                // Runtime package helpers are visible only inside their defining templates.
                let visible = (imported[file] ?? []).compactMap { $0 == "SwiftTLA" ? nil : external[$0] }
                var reader = ModelReader(file: file, shared: shared + visible.flatMap(\.libraries), sharedStructs: plain)
                reader.imports = visible.map(\.types)
                reader.libraryModules = libraryModules
                reader.declarationFiles = files
                reader.values = values
                reader.copies = copies
                for (name, id) in dependencies[declaration.id, default: [:]] {
                    reader.members[name] = members[id]
                    reader.targets[name] = read[id]
                    if let child = identities[id], !record.canExpose(child) {
                        reader.lessVisibleTypes.insert(name)
                    }
                }
                guard let header = headers[declaration.id] else { continue }
                let nested = owners[declaration.id].map(modelIDs.contains) ?? false
                let (issues, _, receivers) = authoring(in: declaration, nestedInModel: nested,
                                                        parameters: header.parameters)
                for issue in issues {
                    let refusal = ExprReader(file: file).refuse(issue.node, authored(issue))
                    diagnostics.append(Diagnostic(refusal, locations[file]))
                }
                if header.parameters.isTemplate {
                    var valid = issues.isEmpty
                    for (_, type) in header.members.supplied.sorted(by: { $0.key < $1.key }) {
                        guard let clause = type.genericArgumentClause else {
                            if !header.modelParameters.contains(Name.unescaped(type.name.text)) {
                                guard let id = dependencies[declaration.id]?[type.name.text],
                                      let member = members[id], member.requirements.isEmpty else {
                                    let issue = ExprReader(file: file).refuse(type,
                                        "Supply a checked model with no required links for this owned member.")
                                    diagnostics.append(Diagnostic(issue, locations[file]))
                                    valid = false
                                    continue
                                }
                            }
                            continue
                        }
                        guard let id = dependencies[declaration.id]?[type.name.text], let child = headers[id],
                              child.modelParameters.isEmpty, child.keyParameters.isEmpty,
                              clause.arguments.count == child.valueParameters.count else {
                            let issue = ExprReader(file: file).refuse(clause,
                                "Supply the payload types of a visible generic model from the declaring module.")
                            diagnostics.append(Diagnostic(issue, locations[file]))
                            valid = false
                            continue
                        }
                    }
                    if valid, !nested { accepted?(file, .template(header, receivers: receivers)) }
                    continue
                }
                if issues.isEmpty, let result = reader.read(declaration, header: header), reader.refusals.isEmpty {
                    if result.member.requirements.isEmpty { read[declaration.id] = result.model }
                    effects[declaration.id] = result.effects
                    members[declaration.id] = result.member
                    if !ServiceProperty.all(in: declaration).isEmpty { serviceClients.insert(declaration.id) }
                    // The attached macro writes no machine for a declaration it cannot read alone (`needsTargetNames`):
                    // this target binding writes it, from the same answer to the same question.
                    let usesImports = reader.usesTargetDeclarations || record.canNameMachine && attachedImports.map {
                        Gate.check(declaration: declaration, nestedInModel: nested, shared: $0).needsTargetNames
                    } == true
                    if accepted != nil || usesImports {
                        let checked = reader.declarationResult(header: header, result: result, receivers: receivers)
                        if !nested, result.member.requirements.isEmpty,
                           dependencies[declaration.id, default: [:]].values.allSatisfy({ read[$0] != nil }) {
                            accepted?(file, checked)
                        }
                        if usesImports {
                            importedModels[declaration.id] = .init(file: file, declaration: declaration, record: record,
                                owner: checked, modules: reader.usedModules.sorted())
                        }
                    }
                }
                diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]) }
                warnings += reader.warnings.map { Diagnostic($0, locations[$0.span.file], severity: .warning) }
            }
            for (file, alias, type, modules) in selected {
                func refuse(_ message: String) {
                    let failure = ExprReader(file: file).refuse(alias, message)
                    diagnostics.append(Diagnostic(failure, locations[file]))
                }
                let candidates = (imported[file] ?? []).filter { module in
                    modules.contains(module) && (type.module == nil || type.module == module)
                }
                guard let module = candidates.first else {
                    refuse("Import a checked module that declares '\(type.name)' as a public generic model in this file.")
                    continue
                }
                guard candidates.count == 1, type.module != nil ||
                      (scopes[nil]?[type.name] == nil && fileScopes[file]?[type.name] == nil) else {
                    refuse("The generic model '\(type.name)' is ambiguous. Qualify its name with the declaring module.")
                    continue
                }
                if let errors = rejected[module]?[type.name] {
                    diagnostics += errors
                    continue
                }
                guard let template = templates[module]?[type.name] else {
                    refuse("Declare '\(type.name)' as a public generic model in '\(module)'.")
                    continue
                }
                let holder = template.declaration
                var header = template.header
                guard let arguments = type.arguments, alias.genericParameterClause == nil, header.keyParameters.isEmpty,
                      let parameters = holder.genericParameterClause?.parameters, parameters.count == arguments.count,
                      let origin = files[holder.root.id] else {
                    refuse("Supply one concrete argument per model or value parameter on the imported holder.")
                    continue
                }
                guard !specializations.contains(where: { $0.record.name == alias.name.text }),
                      !order.contains(where: { $0.1.name == alias.name.text }) else {
                    refuse("Give each exported specialization a distinct name in this target.")
                    continue
                }
                // The record is compiled in a separate file in the consuming module.
                // Its extension must have access to the alias and every type it names.
                guard header.modelParameters.isEmpty || header.valueParameters.isEmpty else {
                    refuse("An owned model parameter must be specialized separately from Sendable payloads.")
                    continue
                }
                guard !alias.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }) else {
                    refuse("Make the alias '\(alias.name.text)' visible to the generated bindings in this target.")
                    continue
                }
                guard let defining = external[module] else {
                    refuse("The generic model's module could not be read.")
                    continue
                }
                var reader = ModelReader(file: origin, shared: defining.libraries)
                reader.declarationFiles = files
                reader.values = values
                reader.copies = copies
                reader.imports = [defining.types]
                reader.templates = templates[module] ?? [:]
                var caller = ExprReader(file: file)
                SharedTypes.install((imported[file] ?? []).compactMap { external[$0]?.types }, hiding: [], in: &caller)
                let actual = TypeReader(expressions: caller)
                var argumentsHeld: [SyntaxIdentifier] = []
                var payloads: [String] = []
                for (formal, argument) in zip(parameters, arguments) {
                    let parameter = Name.unescaped(formal.name.text)
                    if header.valueParameters.contains(parameter) {
                        guard case .type(let syntax) = argument.argument else {
                            refuse("A value argument must be a concrete model value type.")
                            continue
                        }
                        do {
                            let value = try actual.read(syntax)
                            // Render from resolved types. In particular, Bool and Swift.Bool
                            // name the same constrained extension and the same finite input set.
                            switch value {
                            case .bool: payloads.append("Swift.Bool")
                            case .int: payloads.append("Swift.Int")
                            case .string: payloads.append("Swift.String")
                            default:
                                refuse("Bind '\(parameter)' to a standard scalar with a concrete checking domain.")
                                continue
                            }
                            reader.boundValues[parameter] = value
                        } catch {
                            diagnostics.append(Diagnostic(error, locations[file]))
                        }
                        continue
                    }
                    guard case .type(let syntax) = argument.argument, let model = syntax.as(IdentifierTypeSyntax.self),
                          model.genericArgumentClause == nil,
                          fileScopes[file]?[model.name.text] == nil,
                          let id = scopes[nil]?[model.name.text],
                          let concrete = members[id] else {
                        refuse("Supply a concrete model accepted in this target for '\(parameter)'.")
                        continue
                    }
                    // The generated extension imports the declaring library. A bare name
                    // must still identify the same child in the new file.
                    if let other = (imported[file] ?? []).first(where: { exportedModels[$0]?.contains(model.name.text) == true }) {
                        refuse("'\(model.name.text)' is also a model in '\(other)'. Give the local receiver a distinct name.")
                        continue
                    }
                    guard read[id] != nil, !concrete.model.checkedOnlyInHolder else {
                        refuse("Supply a separately checked concrete model visible to this target's bindings for '\(parameter)'.")
                        continue
                    }
                    // Every role holding this receiver must account for its outputs.
                    let roles = header.members.targets.compactMap { name, target in
                        target.receiver == parameter ? name : nil
                    }
                    let handled = Set(header.members.handlers.values.map(\.handle))
                    guard !serviceClients.contains(id),
                          concrete.outputs == nil || (!roles.isEmpty && handled.isSuperset(of: roles)) else {
                        refuse("A generic @Owned argument for '\(parameter)' has unhandled @Outputs or @Service declarations.")
                        continue
                    }
                    guard concrete.model.keyParameters.isEmpty else {
                        refuse("Use a concrete model with no unbound TLAKey parameters for '\(parameter)'.")
                        continue
                    }
                    argumentsHeld.append(id)
                    reader.members[parameter] = concrete
                }
                guard reader.members.count + reader.boundValues.count == arguments.count else { continue }
                let receivers = argumentsHeld.compactMap { identities[$0] }
                guard receivers.count == header.modelParameters.count else {
                    refuse("The consumer needs one checked declaration record for each receiver.")
                    continue
                }
                // Swift aliases share a single nominal type. Two aliases for the same
                // specialization would declare the same constrained property twice.
                if let earlier = bindings.first(where: {
                    $0.module == module && $0.template.name == holder.name.text &&
                        $0.receivers.map(\.key) == receivers.map(\.key) && $0.payloads == payloads
                }) {
                    refuse("'\(earlier.alias.name)' already exports this concrete specialization. Use that alias.")
                    continue
                }
                header.name = Name(alias.name.text)
                if let result = reader.read(holder, header: header), reader.refusals.isEmpty {
                    // A payload sent by an owner has the owner's concrete call
                    // sites as its domain. It still cannot be a standalone alias.
                    let heldPayload = held.contains(alias.id)
                        && header.hasPayloadRefusal(for: result.model)
                    if result.member.requirements.isEmpty && (!result.model.checkedOnlyInHolder || heldPayload) {
                        let record = Record(alias, file: file, enclosing: [])
                        members[alias.id] = result.member
                        read[alias.id] = result.model
                        specializations.append((result.model, record))
                        held.formUnion(argumentsHeld)
                        bindings.append(.init(declaration: holder, suppliedRoles: result.member.suppliedRoles,
                            settingPaths: result.member.settingPaths, alias: record,
                            template: Record(holder, file: origin, enclosing: []),
                            module: module, parameters: header.modelParameters + header.valueParameters,
                            receivers: receivers, payloads: payloads,
                            stored: header.modelParameters.map { reader.receiverValues[$0] ?? [] },
                            owner: reader.declarationResult(header: header, result: result,
                                receivers: template.receivers)))
                    } else {
                        refuse("A standalone specialization needs closed links and finite external inputs.")
                    }
                }
                diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]) }
                warnings += reader.warnings.map { Diagnostic($0, locations[$0.span.file], severity: .warning) }
            }
            let finished = Set(ready.map(\.declaration.id))
            let bound = Set(selected.map(\.alias.id))
            waiting.removeAll { finished.contains($0.declaration.id) }
            aliases.removeAll { bound.contains($0.alias.id) }
        }
        // A value only a holder sends needs a holder: a model no model of the module holds says its values with `@In`.
        for (id, _) in order where !held.contains(id) {
            guard let model = read[id], model.checkedOnlyInHolder else { continue }
            for parameter in model.actions.flatMap(\.parameters) where parameter.domain == .sentByHolder {
                let refusal = Refusal(message: missingDomain(parameter.name.swift), span: parameter.span)
                diagnostics.append(Diagnostic(refusal, locations[parameter.span.file]))
            }
            read[id] = nil
        }
        let declarations = order.compactMap { id, record in read[id].map { ($0, record) } } + specializations
        let records = order.compactMap { id, record in members[id].map { _ in record } }
            + bindings.map(\.alias)
        var result = Result(declarations: declarations, memberRecords: records, diagnostics: diagnostics, warnings: warnings)
        for (key, records) in Dictionary(grouping: order, by: { $0.1.key }) {
            guard records.count == 1, let (id, _) = records.first else { continue }
            result.effects[key] = effects[id]
            result.memberSettings[key] = members[id]?.memberSettings
            result.publicationCounts[key] = members[id]?.publicationCounts
            if let member = members[id], !member.enabledSites.isEmpty {
                result.enabledMembers[key] = member.queriedSites
                    .filter { !$0.site.path.isEmpty }
            }
        }
        result.importedModels = order.compactMap { id, _ in members[id] == nil ? nil : importedModels[id] }
        if !result.importedModels.isEmpty {
            result.siblingFiles = inputs.map(\.1)
        }
        for model in result.importedModels {
            for module in model.modules { result.importedFiles[module] = libraryFiles[module] }
        }
        result.bindings = bindings
        for binding in bindings {
            result.effects[binding.alias.key] = binding.owner.effects
            let sites = binding.owner.queriedSites.filter { !$0.site.path.isEmpty }
            if !sites.isEmpty { result.enabledMembers[binding.alias.key] = sites }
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

    /// The rule the refusal names, the same id the macro reports.
    package let rule: GateRule
    public let message: String
    public let span: SourceSpan
    public let line: Int
    public let column: Int
    public let severity: Severity

    /// Line and column are 0 when the gate holds no converter for the refusal's file.
    init(_ refusal: Refusal, _ locations: SourceLocationConverter?, severity: Severity = .error) {
        rule = refusal.rule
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
    let reason: Reason
    let span: SourceSpan
    /// Whether a sibling declaration can affect this refusal. No sibling changes a `local` refusal: it is about what the
    /// model itself declares, such as a label's spelling or a domain that reads the model's own state.
    enum Evidence { case unresolved, missingName, targetName, writeOrder, local }
    var evidence: Evidence = .unresolved

    init(_ reason: Reason, span: SourceSpan, evidence: Evidence = .unresolved) {
        self.reason = reason
        self.span = span
        self.evidence = evidence
    }

    /// A refusal whose rule has no case of its own yet.
    init(message: String, span: SourceSpan, evidence: Evidence = .unresolved) {
        self.init(.unsorted(message), span: span, evidence: evidence)
    }

    var rule: GateRule { reason.rule }
    var message: String { reason.message }
}

extension Gate {
    static func missingDomain(_ name: String) -> String {
        "Say which values `\(name)` can take with `@In(...)`."
    }

    /// The type names of a model's `@Owned` and `@Linked` members, as their starting values name
    /// them, and of the models its refinements return.
    package static func heldTypes(_ declaration: StructDeclSyntax) -> Set<String> {
        let parameters = Set(declaration.genericParameterClause?.parameters.map { $0.name.text } ?? [])
        var result: Set<String> = []
        func add(_ type: TypeSyntax) {
            let name = type.as(IdentifierTypeSyntax.self)?.name.text ?? type.trimmedDescription
            if !parameters.contains(name) { result.insert(name) }
        }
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
                add(dictionary.value)
                continue
            }
            if let annotation = binding.typeAnnotation?.type, binding.initializer == nil {
                add(annotation)
                continue
            }
            guard let made = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                let type = made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text else { continue }
            result.insert(type)
        }
        return result
    }
}

extension Gate {
    /// An authoring check's refusal keeps the rule its check named.
    static func authored(_ issue: SwiftDiagnostics.Diagnostic) -> Refusal.Reason {
        guard let message = issue.diagMessage as? AuthoringMessage else { return .unsorted(issue.message) }
        return .checked(message.rule, message.message)
    }
}
