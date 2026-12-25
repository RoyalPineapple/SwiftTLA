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
            read(sources: sources, values: values, copies: copies, libraries: libraries, unread: unread)
        }
    }

    static func parse(_ source: String) -> SourceFileSyntax {
        CompilerStack.run(required: CompilerStack.parserStack) {
            var parser = Parser(source, maximumNestingLevel: CompilerStack.maximumNestingLevel)
            return SourceFileSyntax.parse(from: &parser)
        }
    }

    private static func read(
        sources: [(file: String, source: String)], values: [String: String],
        copies: [String: Int], libraries: [String: [(file: String, source: String)]], unread: Set<String>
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
        for (file, source) in sources {
            let parsed = parse(source)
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
        // `typealias BellDriver = Driver<FadingBell>` names a model for a generic model's model parameters.
        var aliases: [(file: String, alias: TypeAliasDeclSyntax)] = []
        for (file, tree) in trees {
            // A model names the library's service protocols without declaring them, so a protocol of the module with
            // one of their names would be taken for the library's.
            for declared in tree.statements.compactMap({ $0.item.as(ProtocolDeclSyntax.self) })
            where libraryServices[declared.name.text] != nil {
                let message = "`\(declared.name.text)` is the name of the library's service protocol. Give yours another "
                    + "name, or declare it inside the model that uses it."
                diagnostics.append(Diagnostic(ExprReader(file: file).refuse(declared.name, message), locations[file]))
            }
            aliases += tree.statements.compactMap { $0.item.as(TypeAliasDeclSyntax.self) }.map { (file, $0) }
            shared += tree.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            let structs = tree.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            plain += structs.filter { modelAttribute(in: $0, names: macros.names) == nil }
            let start = waiting.count
            for item in tree.statements {
                if let declaration = item.item.as(DeclSyntax.self) { collect(declaration, file: file) }
            }
            var world = ClosedWorld(file: file, hasModel: waiting.count > start)
            world.modelNames = macros.names
            let imports = Set(tree.statements.compactMap { $0.item.as(ImportDeclSyntax.self)?.path.trimmedDescription })
            world.libraries = imports.intersection(external.keys)
            imported[file] = world.libraries.sorted()
            world.scan(tree, models: modelIDs)
            diagnostics += world.refusals.map { Diagnostic($0, locations[file]) }
        }
        guard diagnostics.isEmpty else { return Result(declarations: [], memberRecords: [], diagnostics: diagnostics) }
        waiting.removeAll { unread.contains($0.file) }
        let order = waiting.map { ($0.declaration.id, $0.record) }
        let declared = Dictionary(uniqueKeysWithValues: waiting.map { ($0.declaration.id, ($0.file, $0.declaration)) })
        var read: [SyntaxIdentifier: Model] = [:]
        var members: [SyntaxIdentifier: Member] = [:]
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
            func makeReader(_ file: String, _ declaration: StructDeclSyntax) -> ModelReader {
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
                return reader
            }
            for (file, declaration, _) in ready {
                var reader = makeReader(file, declaration)
                let header: ModelHeader
                do { header = try modelHeader(declaration, names: macros.names) } catch {
                    let refusal = ExprReader(file: file).refuse(error.source, error.message)
                    diagnostics.append(Diagnostic(refusal, locations[file]))
                    continue
                }
                // A generic member is read again with the holder's type arguments, as Swift specializes it: every
                // type parameter is that type, so the member's state and steps are the holder's to export.
                reader.specialize = { name, arguments in
                    guard let id = dependencies[declaration.id]?[name], let (file, generic) = declared[id],
                          let header = try? modelHeader(generic, names: macros.names),
                          header.keyParameters.count == arguments.count else { return nil }
                    var specialized = makeReader(file, generic)
                    specialized.typeArguments = Dictionary(uniqueKeysWithValues: zip(header.keyParameters, arguments))
                    let member = specialized.read(generic, header: header)?.member
                    return member.map { .success($0) } ?? .failure(ModelReader.Specialization(messages: specialized.refusals.map(\.message)))
                }
                // A model with a member of a type parameter is read where a holder names that type.
                guard header.modelParameters.isEmpty else { continue }
                let nested = owners[declaration.id].map(modelIDs.contains) ?? false
                let issues = authoringDiagnostics(in: declaration, nestedInModel: nested, modelNames: macros.names)
                for issue in issues {
                    let refusal = ExprReader(file: file).refuse(issue.node, issue.message)
                    diagnostics.append(Diagnostic(refusal, locations[file]))
                }
                if issues.isEmpty, let result = reader.read(declaration, header: header) {
                    if result.member.requirements.isEmpty { read[declaration.id] = result.model }
                    members[declaration.id] = result.member
                }
                diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]) }
                warnings += reader.warnings.map { Diagnostic($0, locations[$0.span.file], severity: .warning) }
            }
            let finished = Set(ready.map(\.declaration.id))
            waiting.removeAll { finished.contains($0.declaration.id) }
        }
        var declarations = order.compactMap { id, record in read[id].map { ($0, record) } }
        for (file, alias) in aliases {
            guard let named = alias.initializer.value.as(IdentifierTypeSyntax.self),
                  let arguments = named.genericArgumentClause?.arguments,
                  let id = scopes[nil]?[named.name.text], let (genericFile, generic) = declared[id],
                  var header = try? modelHeader(generic, names: macros.names), !header.modelParameters.isEmpty else { continue }
            header.name = Name(alias.name.text)
            func refuse(_ node: some SyntaxProtocol, _ message: String) {
                diagnostics.append(Diagnostic(ExprReader(file: file).refuse(node, message), locations[file]))
            }
            guard header.keyParameters.isEmpty, arguments.count == header.modelParameters.count else {
                refuse(named, "Name one model for each of `\(named.name.text)`'s type parameters.")
                continue
            }
            var reader = ModelReader(file: genericFile, shared: shared, sharedStructs: plain)
            reader.modelNames = macros.names
            reader.declarationFiles = files
            reader.values = values
            reader.copies = copies
            var given = true
            for (parameter, argument) in zip(header.modelParameters, arguments) {
                guard case .type(let type) = argument.argument, let member = scopes[nil]?[type.trimmedDescription].flatMap({ members[$0] }) else {
                    refuse(argument, "`\(argument.trimmedDescription)` is not a `@TLAModel` the gate accepted.")
                    given = false
                    break
                }
                reader.modelArguments[parameter] = member
            }
            guard given else { continue }
            if let result = reader.read(generic, header: header) {
                declarations.append((result.model, Record(alias, of: generic, file: file)))
            }
            diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]) }
        }
        let records = order.compactMap { id, record in members[id].map { _ in record } }
        return Result(declarations: declarations, memberRecords: records, diagnostics: diagnostics, warnings: warnings)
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
    /// The refusal holds whatever the model's siblings declare, so the attached macro reports it too.
    var definite = false
}

extension Gate {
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
    private static func heldTypes(_ declaration: StructDeclSyntax) -> Set<String> {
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
            guard let made = binding.initializer?.value.as(FunctionCallExprSyntax.self) else { continue }
            // A generic member, `Mailbox<Dish>(capacity: 2)`, depends on its generic model.
            let called = made.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? made.calledExpression
            guard let type = called.as(DeclReferenceExprSyntax.self)?.baseName.text else { continue }
            result.insert(type)
        }
        return result
    }
}
