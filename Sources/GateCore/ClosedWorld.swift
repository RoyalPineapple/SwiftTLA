import SwiftSyntax
import SwiftTLACheckedModel

/// The reader sees only syntax, so it knows which operation Swift runs only while the standard
/// words keep their standard meaning. These declarations can change that meaning without any
/// change at the place a model uses the word, so a file that goes through the gate may not
/// hold them.
struct ClosedWorld {
    /// Standard types whose members the subset gives a meaning to.
    static let standardTypes: Set<String> = [
        "Int", "Bool", "String", "FormalString", "Set", "Array", "Dictionary", "TotalMap", "OneOf", "Optional", "Range", "ClosedRange",
        "Sequence", "Collection", "BidirectionalCollection", "RandomAccessCollection", "MutableCollection", "RangeReplaceableCollection",
        "SetAlgebra", "ZSequences", "ZeroBasedSequence", "TLCComparison",
        "Equatable", "Hashable", "Comparable", "CaseIterable", "BinaryInteger", "FixedWidthInteger", "SignedInteger", "Numeric",
        "AdditiveArithmetic", "ExpressibleByIntegerLiteral", "ExpressibleByArrayLiteral", "ExpressibleByDictionaryLiteral",
        "ExpressibleByStringLiteral", "ExpressibleByBooleanLiteral", "ExpressibleByNilLiteral",
        // What the standard words give back on the way: an extension of one of these is on the path of a word too.
        "ArraySlice", "Slice", "Substring", "Character", "ReversedCollection", "LazySequence", "LazyCollection", "LazyMapSequence",
        "LazyFilterSequence", "IndexingIterator", "EnumeratedSequence", "Zip2Sequence", "PartialRangeFrom", "PartialRangeUpTo",
        "PartialRangeThrough", "StrideTo", "StrideThrough", "Strideable", "IteratorProtocol", "LazySequenceProtocol",
        "LazyCollectionProtocol", "SignedNumeric", "CustomStringConvertible", "Sendable", "Int8", "Int16", "Int32", "Int64", "UInt",
        "UInt8", "UInt16", "UInt32", "UInt64", "Double", "Float"
    ]
    /// Names the compiler asks for when it gives a literal its type.
    static let literalTypes: Set<String> = [
        "IntegerLiteralType", "BooleanLiteralType", "StringLiteralType", "FloatLiteralType", "ExtendedGraphemeClusterLiteralType",
        "UnicodeScalarLiteralType"
    ]
    static let freeWords: Set<String> = ["min", "max", "abs", "assert"]
    /// What Swift writes itself for a value type; a hand-written one may disagree with the mathematics.
    /// `_rawHashValue(seed:)` is the hash `Set` and `Dictionary` read.
    static let synthesized: Set<String> = ["==", "<", "hash", "_rawHashValue", "hashValue", "allCases", "~="]
    /// The conformances an extension may add: none of them brings an `==` or a hash. Any other can, and not only through a
    /// member named `==`: `RawRepresentable`, `Strideable`, `OptionSet` and the protocols that refine them compare by
    /// their own requirements, and Swift picks that default over the macro's memberwise `==` when `Equatable` comes
    /// from the same extension. A protocol of the module is allowed when everything it refines is.
    static let identityFreeConformances: Set<String> = [
        "Sendable", "CustomStringConvertible", "CustomDebugStringConvertible", "Encodable", "Decodable", "Codable",
        "Copyable", "Escapable", "BitwiseCopyable"
    ]
    /// Members that stand in for the fields when a standard protocol compares or hashes a value.
    static let identityProperties: Set<String> = ["hashValue", "allCases", "rawValue", "_rawValue"]
    static let modules: Set<String> = ["SwiftTLA", "SwiftTLATesting", "SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLAStandardLibraries"]

    let file: String
    let hasModel: Bool
    var libraries: Set<String> = []
    private(set) var refusals: [Refusal] = []

    init(file: String, hasModel: Bool) {
        self.file = file
        self.hasModel = hasModel
    }

    private func span(_ node: some SyntaxProtocol) -> SourceSpan {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        return SourceSpan(file: file, utf8: start..<max(start, node.endPositionBeforeTrailingTrivia.utf8Offset))
    }

    private mutating func refuse(_ node: some SyntaxProtocol, _ message: String) {
        refusals.append(Refusal(message: message, span: span(node)))
    }

    private mutating func refuse(_ node: some SyntaxProtocol, _ reason: Refusal.Reason) {
        refusals.append(Refusal(reason, span: span(node)))
    }

    /// Every `typealias` of the file by its bare name, wherever it is written.
    private(set) var aliases: [String: TypeSyntax] = [:]
    /// What each name of the module stands for: an alias's type, or the protocols a protocol refines. Another file's
    /// alias or protocol can carry a conformance into an extension of this file.
    var moduleNames: [String: [TypeSyntax]] = [:]

    /// The names in `tree` that can stand for other types: its aliases and its protocols.
    static func names(in tree: SourceFileSyntax) -> [String: [TypeSyntax]] {
        let all = Declarations(viewMode: .sourceAccurate)
        all.walk(tree)
        return all.names
    }

    private final class Declarations: SyntaxVisitor {
        var models: [AttributeSyntax] = []
        /// The enums marked `@Outputs`, wherever they are written.
        var outputs: [EnumDeclSyntax] = []
        override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
            if attributeName(node) == Vocabulary.model { models.append(node) }
            if attributeName(node) == Vocabulary.outputs, node.arguments == nil,
               let enumeration = node.parent?.parent?.as(EnumDeclSyntax.self) {
                outputs.append(enumeration)
            }
            return .visitChildren
        }

        var found: [String: TypeSyntax] = [:]
        var names: [String: [TypeSyntax]] = [:]
        override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
            found[node.name.text] = node.initializer.value
            names[node.name.spelling, default: []].append(node.initializer.value)
            return .visitChildren
        }
        override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
            names[node.name.spelling, default: []] += node.inheritanceClause?.inheritedTypes.map(\.type) ?? []
            return .visitChildren
        }
    }

    mutating func scan(_ tree: SourceFileSyntax, models: Set<SyntaxIdentifier> = []) {
        let all = Declarations(viewMode: .sourceAccurate)
        all.walk(tree)
        aliases = all.found
        if moduleNames.isEmpty { moduleNames = all.names }
        importsUnreadModule = exportsUnreadModule || !Self.unreadImports(in: tree, read: libraries).isEmpty
        // Every model in a successful module check needs a record. Never silently omit a
        // declaration the top-level reader cannot see, including one hidden by #if.
        for mark in all.models {
            guard let model = mark.parent?.parent?.as(StructDeclSyntax.self) else {
                refuse(mark, Gate.modelHostMessage)
                continue
            }
            if !models.contains(model.id) {
                refuse(mark, "Declare the model at file scope, in another model or in a plain enum namespace, outside conditional compilation.")
            }
        }
        // A model's outputs belong to the model: its `@Outputs` enum is a member of its struct.
        for enumeration in all.outputs {
            let owner = enumeration.parent?.parent?.parent?.parent?.as(StructDeclSyntax.self)
            if owner.map({ models.contains($0.id) }) != true {
                refuse(enumeration.name, "Declare the @Outputs enum '\(enumeration.name.text)' inside its @TLAModel struct: "
                    + "a model's outputs belong to the model.")
            }
        }
        for item in tree.statements { scan(item.item, inExtension: false) }
        // Any declaration named `assert` outside a model's own body, in any spelling, can hide the model's `assert`:
        // the app then calls it while the check reads the model's. A model's own members are judged where it calls them.
        let hiding = HidingAssert(models: models)
        hiding.walk(tree)
        for name in hiding.found { refuse(name, Self.hidingAssertMessage) }
        // `@_implements` lets a member with any name stand in for `==`, `hash(into:)` or `hashValue`, so the
        // fingerprint search would merge states the mathematics tells apart.
        let implements = Implements(viewMode: .sourceAccurate)
        implements.walk(tree)
        for (attribute, owner, member) in implements.found {
            refuse(attribute, .handWrittenIdentity(owner: owner, member: member, throughImplements: true))
        }
        // These put code or data where the loader or the linker finds it by name, so it runs without being called or
        // replaces a function Swift would call. It runs in a check's own process as much as in the app's.
        let linkage = LinkageAttributes(viewMode: .sourceAccurate)
        linkage.walk(tree)
        for (attribute, name) in linkage.found {
            refuse(attribute, .checked(.unsafeConstruct, "`@\(name)` places this declaration where the loader or the "
                + "linker finds it by name, so it can run without being called, in the check's process too, and do what "
                + "the checker never saw. Call the code from the model instead."))
        }
    }

    static let linkageAttributes: Set<String> = [
        "section", "_section", "used", "_used", "cdecl", "_cdecl", "_silgen_name", "_extern", "_expose"
    ]

    private final class LinkageAttributes: SyntaxVisitor {
        var found: [(AttributeSyntax, String)] = []
        override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
            if let name = attributeName(node), ClosedWorld.linkageAttributes.contains(name) { found.append((node, name)) }
            return .visitChildren
        }
    }

    static let hidingAssertMessage = "A declaration named `assert` can hide a model's `assert`, which the check then never sees. Rename it."

    /// The names of declarations, bindings and parameters spelled `assert`, outside the models' own bodies.
    private final class HidingAssert: SyntaxVisitor {
        let models: Set<SyntaxIdentifier>
        var found: [TokenSyntax] = []
        init(models: Set<SyntaxIdentifier>) {
            self.models = models
            super.init(viewMode: .sourceAccurate)
        }

        /// How many model bodies the walk is inside. There a plain `assert` member is judged where the model calls it,
        /// but a backticked one is not: the call-site rule looks the name up as written.
        private var inModel = 0

        private func check(_ name: TokenSyntax?) {
            guard let name, name.identifier?.name == "assert", inModel == 0 || name.text != "assert" else { return }
            found.append(name)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            if models.contains(node.id) {
                inModel += 1
            } else {
                check(node.name)
            }
            return .visitChildren
        }
        override func visitPost(_ node: StructDeclSyntax) {
            if models.contains(node.id) { inModel -= 1 }
        }
        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: AssociatedTypeDeclSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: EnumCaseElementSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind { check(node.identifier); return .visitChildren }
        override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
            check(node.secondName ?? node.firstName)
            return .visitChildren
        }
        override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
        override func visit(_ node: ClosureParameterSyntax) -> SyntaxVisitorContinueKind {
            check(node.secondName ?? node.firstName)
            return .visitChildren
        }
        override func visit(_ node: GenericParameterSyntax) -> SyntaxVisitorContinueKind { check(node.name); return .visitChildren }
    }

    /// Every `@_implements`, in any spelling, with the type it is written in and the requirement it stands for.
    private final class Implements: SyntaxVisitor {
        var found: [(AttributeSyntax, String, String)] = []
        override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
            guard attributeName(node) == "_implements" else { return .visitChildren }
            // A backticked `@_implements` is not parsed into its parts, so its requirement is read from the text.
            var member = "a protocol requirement"
            if case .implementsArguments(let arguments)? = node.arguments {
                member = arguments.declName.baseName.spelling
            } else if let text = node.arguments?.trimmedDescription, let comma = text.firstIndex(of: ",") {
                let name = String(text[text.index(after: comma)...].prefix { $0 != "(" }.filter { $0 != " " && $0 != "`" })
                if !name.isEmpty { member = name }
            }
            if member == "hash" { member = "hash(into:)" }
            var owner = "this declaration"
            var parent = node.parent
            while let next = parent {
                if let type = next.asProtocol(NamedDeclSyntax.self), !next.is(FunctionDeclSyntax.self) {
                    owner = type.name.spelling
                    break
                }
                if let extended = next.as(ExtensionDeclSyntax.self) {
                    owner = extended.extendedType.trimmedDescription
                    break
                }
                parent = next.parent
            }
            found.append((node, owner, member))
            return .visitChildren
        }
    }

    /// The standard type a written type reaches, if it reaches one: through `Swift.`, through a
    /// member such as `Dictionary.Values`, through sugar, or through this file's aliases.
    private func standard(_ type: TypeSyntax, _ seen: Set<String> = []) -> String? {
        if type.is(ArrayTypeSyntax.self) { return "Array" }
        if type.is(DictionaryTypeSyntax.self) { return "Dictionary" }
        if type.is(OptionalTypeSyntax.self) || type.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return "Optional" }
        var names: [String] = []
        var rest: TypeSyntax? = type
        while let next = rest {
            if let member = next.as(MemberTypeSyntax.self) {
                names.append(member.name.text)
                rest = member.baseType
            } else if let plain = next.as(IdentifierTypeSyntax.self) {
                names.append(plain.name.text)
                rest = nil
            } else {
                // A base that is not a name, such as `[Int].Index`.
                return standard(next, seen) ?? type.trimmedDescription
            }
        }
        if names.last == "Swift" { return names.first }
        for name in names {
            if Self.standardTypes.contains(name) { return name }
            if !seen.contains(name), let target = aliases[name], let reached = standard(target, seen.union([name])) { return reached }
        }
        return nil
    }

    /// The first conformance in `type` that is not known to be free of identity, through attributes, compositions, the
    /// module's aliases and the protocols the module declares. A name the module declares means that declaration, even
    /// one spelled like an allowed protocol; an allowed name stands for the standard protocol only where nothing else
    /// can declare it: written `Swift.Name`, or in a file that imports no module the gate does not read.
    private func conformanceWithIdentity(in type: TypeSyntax, _ seen: Set<String> = []) -> String? {
        if let attributed = type.as(AttributedTypeSyntax.self) { return conformanceWithIdentity(in: attributed.baseType, seen) }
        if type.is(SuppressedTypeSyntax.self) { return nil }
        if let composition = type.as(CompositionTypeSyntax.self) {
            return composition.elements.lazy.compactMap { conformanceWithIdentity(in: $0.type, seen) }.first
        }
        if let member = type.as(MemberTypeSyntax.self), member.baseType.as(IdentifierTypeSyntax.self)?.name.spelling == "Swift" {
            let name = member.name.spelling
            return Self.identityFreeConformances.contains(name) ? nil : name
        }
        guard let name = type.as(IdentifierTypeSyntax.self)?.name.spelling else { return type.trimmedDescription }
        if let targets = moduleNames[name] {
            guard !seen.contains(name) else { return name }
            return targets.lazy.compactMap { conformanceWithIdentity(in: $0, seen.union([name])) }.first
        }
        return Self.identityFreeConformances.contains(name) && !importsUnreadModule ? nil : name
    }

    /// Whether the file imports a module whose declarations the gate does not read, which can declare any name.
    private var importsUnreadModule = false
    /// Whether another file of the module re-exports such a module with `@_exported import`, which puts its names in
    /// every file.
    var exportsUnreadModule = false

    /// The imports in `tree`, at any depth, of modules the gate does not read, other than those in `read`.
    static func unreadImports(in tree: SourceFileSyntax, read: Set<String> = []) -> [ImportDeclSyntax] {
        final class Imports: SyntaxVisitor {
            var found: [ImportDeclSyntax] = []
            override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
                found.append(node)
                return .skipChildren
            }
        }
        let imports = Imports(viewMode: .sourceAccurate)
        imports.walk(tree)
        return imports.found.filter { declaration in
            guard let path = declaration.path.first?.name.text else { return false }
            return path != "Swift" && !modules.contains(path) && !read.contains(path)
        }
    }

    /// Syntax reachable from a model and the files where it can select
    /// collection predicates. A missing lookup keeps every type comparable.
    struct Lookup {
        var compared = Set<String>()
        var concrete = Set<String>()
        var calls: [String: Set<SyntaxIdentifier>] = [:]
    }
    var lookup: Lookup?

    /// The names the module's models reach: every name written in a model, and every name written in a type, protocol or
    /// extension that a reached name declares. Reading names, not types, can only reach more than the check compares.
    static func lookup(in trees: [SourceFileSyntax]) -> Lookup {
        final class Types: SyntaxVisitor {
            var models: [Syntax] = []
            var declared: [String: [Syntax]] = [:]
            override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
                if Gate.modelAttribute(in: node) != nil { models.append(Syntax(node)) }
                declared[node.name.spelling, default: []].append(Syntax(node))
                return .visitChildren
            }
            override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
                declared[node.name.spelling, default: []].append(Syntax(node))
                return .visitChildren
            }
            override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
                declared[node.name.spelling, default: []].append(Syntax(node))
                return .visitChildren
            }
            override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
                declared[node.name.spelling, default: []].append(Syntax(node))
                return .visitChildren
            }
            override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
                let type = node.extendedType
                let last = type.as(MemberTypeSyntax.self)?.name.spelling ?? type.as(IdentifierTypeSyntax.self)?.name.spelling
                if let last { declared[last, default: []].append(Syntax(node)) }
                return .visitChildren
            }
        }
        let types = Types(viewMode: .sourceAccurate)
        var result = Lookup()
        for tree in trees {
            types.walk(tree)
            for item in tree.statements {
                guard let decl = item.item.as(DeclSyntax.self),
                      decl.is(StructDeclSyntax.self) || decl.is(EnumDeclSyntax.self)
                        || decl.is(ClassDeclSyntax.self) || decl.is(ActorDeclSyntax.self),
                      let type = decl.asProtocol(NamedDeclSyntax.self) else { continue }
                result.concrete.insert(type.name.spelling)
            }
        }
        var waiting = types.models
        while let next = waiting.popLast() {
            for token in next.tokens(viewMode: .sourceAccurate) {
                guard case .identifier = token.tokenKind else { continue }
                let word = token.spelling
                if Subset.closures[word] != nil || word == "count",
                   let access = token.parent?.parent?.as(MemberAccessExprSyntax.self),
                   access.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == access.id {
                    result.calls[word, default: []].insert(next.root.id)
                }
                if result.compared.insert(word).inserted { waiting += types.declared[word] ?? [] }
            }
        }
        return result
    }

    /// Whether the check can compare values of the type `name` (the last part of a qualified name).
    /// An alias of the module stands for what it names, so it is compared when anything it names is.
    private func isCompared(_ name: String, _ seen: Set<String> = []) -> Bool {
        guard let compared = lookup?.compared else { return true }
        let last = name.split(separator: ".").last.map { String($0).filter { $0 != "`" } } ?? name
        if compared.contains(last) { return true }
        guard !seen.contains(last) else { return false }
        return (moduleNames[last] ?? []).contains { target in
            target.tokens(viewMode: .sourceAccurate).contains { token in
                guard case .identifier = token.tokenKind else { return false }
                return isCompared(token.spelling, seen.union([last]))
            }
        }
    }

    private mutating func scan(_ node: some SyntaxProtocol, inExtension: Bool) {
        if let conditional = node.as(IfConfigDeclSyntax.self) {
            // Which branch is compiled is decided elsewhere, so every branch is read.
            for clause in conditional.clauses {
                switch clause.elements {
                case .statements(let items): for item in items { scan(item.item, inExtension: inExtension) }
                case .decls(let members): for member in members { scan(member.decl, inExtension: inExtension) }
                default: break
                }
            }
        } else if let alias = node.as(TypeAliasDeclSyntax.self) {
            let name = alias.name.text
            if name == "Swift" {
                refuse(alias.name, "`typealias Swift` shadows the `Swift` module qualifier, so `Swift.Int` or `Swift.assert` "
                    + "can name something else: give the alias a name of its own.")
            } else if Self.standardTypes.contains(name) || Self.literalTypes.contains(name) {
                refuse(alias.name, "`typealias \(name)` changes what a standard name means for every model in the module: "
                    + "give the alias a name of its own.")
            }
        } else if let fileImport = node.as(ImportDeclSyntax.self) {
            let name = fileImport.path.trimmedDescription
            if hasModel, !Self.modules.contains(name), !libraries.contains(name) {
                refuse(fileImport.path, "A file with a model imports only SwiftTLA: `\(name)` can give standard words another meaning.")
            }
        } else if let declared = node.as(OperatorDeclSyntax.self) {
            refuse(declared.name, "A new operator is not in the subset.")
        } else if let group = node.as(PrecedenceGroupDeclSyntax.self) {
            refuse(group.name, "A precedence group is not in the subset.")
        } else if let function = node.as(FunctionDeclSyntax.self) {
            let name = function.name.text
            let isOperator: Bool =
                switch function.name.tokenKind {
                case .binaryOperator, .prefixOperator, .postfixOperator: true
                default: false
                }
            if isOperator {
                refuse(function.name, "A hand-written operator `\(name)` can replace the standard one the subset reads.")
            } else if !inExtension, Self.freeWords.contains(name) {
                refuse(function.name, "A function named `\(name)` hides the standard one the subset reads.")
            }
        } else if let extended = node.as(ExtensionDeclSyntax.self) {
            let name = extended.extendedType.trimmedDescription
            let named = extended.extendedType.is(IdentifierTypeSyntax.self) || extended.extendedType.is(MemberTypeSyntax.self)
            let known = standard(extended.extendedType)
            let local = extended.extendedType.as(IdentifierTypeSyntax.self)?.name.spelling
            let concrete = local.map { lookup?.concrete.contains($0) == true } ?? false
            marks(in: extended.memberBlock.members, against: known == nil && !concrete ? extended : nil)
            if let reached = known {
                let through = reached == name ? "" : ", which is `\(reached)`,"
                refuse(
                    extended.extendedType,
                    "An extension of `\(name)`\(through) can give a standard word another meaning for every model in the module.")
            } else if !named {
                refuse(extended.extendedType, "An extension names the type it extends, in the subset.")
            } else {
                for inherited in extended.inheritanceClause?.inheritedTypes ?? [] where isCompared(name) {
                    guard let reached = conformanceWithIdentity(in: inherited.type) else { continue }
                    let written = inherited.type.trimmedDescription
                    let through = reached == written.filter { $0 != "`" } ? "" : ", which brings `\(reached)`,"
                    refuse(inherited.type, "An extension that gives `\(name)` `\(written)`\(through) can compare its values by "
                        + "something other than their fields: declare the conformance on the type itself.")
                }
                members(of: extended.memberBlock, owner: name)
            }
        } else if let type = node.as(StructDeclSyntax.self) {
            if let mark = type.attributes.attribute(Vocabulary.library) {
                refuse(mark, "Use `@TLALibrary` on an enum with no cases.")
            }
            members(of: type.memberBlock, owner: type.name.text)
        } else if let type = node.as(EnumDeclSyntax.self) {
            if type.attributes.has(Vocabulary.library), let item = type.memberBlock.members.first(where: { $0.decl.is(EnumCaseDeclSyntax.self) }) {
                refuse(item, "A `@TLALibrary` enum has no cases.")
            }
            members(of: type.memberBlock, owner: type.name.text)
        } else if let type = node.as(ClassDeclSyntax.self) {
            members(type.memberBlock.members, owner: type.name.text, identity: false)
        } else if let type = node.as(ActorDeclSyntax.self) {
            members(type.memberBlock.members, owner: type.name.text, identity: false)
        }
    }

    /// The model marks on an extension's members. Nothing reads them there.
    private mutating func marks(in list: MemberBlockItemListSyntax, against extensionNode: ExtensionDeclSyntax?) {
        for member in list {
            if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
                for clause in conditional.clauses {
                    if case .decls(let inner)? = clause.elements { marks(in: inner, against: extensionNode) }
                }
                continue
            }
            // A protocol outside the module may include standard collections.
            // Swift can select a constrained extension over Sequence's predicate.
            if let extensionNode, let method = member.decl.as(FunctionDeclSyntax.self),
               let sites = lookup?.calls[method.name.spelling], !method.signature.parameterClause.parameters.isEmpty,
               !method.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }) {
                let access = method.modifiers.first {
                    ["private", "fileprivate", "internal", "package", "public"].contains($0.name.text)
                }?.name.text
                // A private member is confined to the extended declaration.
                // A private extension instead defaults its members to fileprivate.
                let visible = access ?? extensionNode.modifiers.first?.name.text
                let fileOnly = visible == "private" || visible == "fileprivate"
                if access != "private", !fileOnly || sites.contains(extensionNode.root.id) {
                    refuse(method.name, "Swift can select this extension's \(method.name.spelling) "
                        + "where the model uses the standard collection predicate. Rename this method.")
                }
            }
            for case let .attribute(attribute) in member.decl.asProtocol(WithAttributesSyntax.self)?.attributes ?? [] {
                if let message = Gate.markOutsideModel(attribute) { refuse(attribute, message) }
            }
        }
    }

    /// A value type in a file with models keeps the equality, hashing and case list Swift writes.
    private mutating func members(of block: MemberBlockSyntax, owner: String) { members(block.members, owner: owner) }

    /// A class or an actor is never a model's state, so its own methods and properties, `==` and hash among them, are
    /// not read (`identity` false); the types declared in it still are.
    private mutating func members(_ list: MemberBlockItemListSyntax, owner: String, identity: Bool = true) {
        for member in list {
            if !identity, member.decl.is(FunctionDeclSyntax.self) || member.decl.is(VariableDeclSyntax.self) {
                continue
            } else if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
                for clause in conditional.clauses {
                    if case .decls(let inner)? = clause.elements { members(inner, owner: owner, identity: identity) }
                }
            } else if let function = member.decl.as(FunctionDeclSyntax.self), Self.synthesized.contains(function.name.spelling) {
                let name = function.name.spelling
                if ["hash", "=="].contains(name), !Gate.mayDefineIdentity(function) { continue }
                let spelled = ["hash": "hash(into:)", "_rawHashValue": "_rawHashValue(seed:)"][name] ?? name
                refuse(function.name, .handWrittenIdentity(owner: owner, member: spelled, throughImplements: false))
            } else if let variable = member.decl.as(VariableDeclSyntax.self) {
                for binding in variable.bindings {
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                    let spelled = name.spelling
                    // A raw value is ordinary Swift on a type the check never compares.
                    guard Self.identityProperties.contains(spelled),
                          !["rawValue", "_rawValue"].contains(spelled) || isCompared(owner) else { continue }
                    refuse(name, .handWrittenIdentity(owner: owner, member: spelled, throughImplements: false))
                }
            } else {
                scan(member.decl, inExtension: true)
            }
        }
    }
}

extension Gate {
    /// The marks SwiftTLA reads only in a model struct's own body. An `@Outputs` enum is a type of its own and is read
    /// wherever it is declared.
    private static let modelMarks: Set<String> = [
        Vocabulary.action, Vocabulary.step, Vocabulary.process, Vocabulary.outputs, Vocabulary.fair, Vocabulary.unfair,
        Vocabulary.refinement, "Invariant", "Reachable", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo",
        "Temporal", "Constraint", "ActionConstraint", "Assumption", "Fairness",
        "Symmetry", "StateView"
    ]

    /// The refusal for `attribute` on a member of an extension, when it is a model mark.
    package static func markOutsideModel(_ attribute: AttributeSyntax) -> String? {
        guard let name = attributeName(attribute), modelMarks.contains(name),
              name != Vocabulary.outputs || attribute.arguments != nil else { return nil }
        return "SwiftTLA reads @\(name) only in the @TLAModel struct's own body, not in an extension. Move this into the struct."
    }

    /// Named types can be aliases or generic parameters, including qualified
    /// spellings. Rule out only signatures that cannot witness Hashable or Equatable.
    package static func mayDefineIdentity(_ function: FunctionDeclSyntax) -> Bool {
        guard function.signature.effectSpecifiers?.asyncSpecifier == nil else { return false }
        let signature = function.signature
        let parameters = signature.parameterClause.parameters
        let isStatic = function.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" }
        switch function.name.spelling {
        case "hash":
            guard !isStatic, parameters.count == 1, let parameter = parameters.first, parameter.firstName.spelling == "into",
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

    private static func canNameNominalType(_ type: TypeSyntax) -> Bool {
        switch type.kind {
        case .arrayType, .dictionaryType, .functionType, .metatypeType, .optionalType, .implicitlyUnwrappedOptionalType:
            return false
        default:
            return true
        }
    }
}

private extension TokenSyntax {
    var spelling: String { identifier?.name ?? text }
}
