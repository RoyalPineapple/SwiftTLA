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
    static let literalTypes: [String: String] = [
        "IntegerLiteralType": "Int", "BooleanLiteralType": "Bool", "StringLiteralType": "String", "FloatLiteralType": "Double",
        "ExtendedGraphemeClusterLiteralType": "String", "UnicodeScalarLiteralType": "String"
    ]
    static let freeWords: Set<String> = ["min", "max", "abs", "assert"]
    /// What Swift writes itself for a value type; a hand-written one may disagree with the mathematics.
    /// `_rawHashValue(seed:)` is the hash `Set` and `Dictionary` read.
    static let synthesized: Set<String> = ["==", "<", "hash", "_rawHashValue", "hashValue", "allCases", "~="]
    static let modules: Set<String> = ["SwiftTLA", "SwiftTLATesting", "SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLAStandardLibraries"]

    /// Member names an extension of a type the module does not declare may not use, besides the ones the
    /// module's own sources write: the words the subset reads, and what Swift calls without the word being
    /// written (`for` calls `makeIterator`, interpolation calls `appendInterpolation`).
    static let standardWords: Set<String> = [
        "count", "isEmpty", "contains", "filter", "allSatisfy", "map", "compactMap", "flatMap", "reduce", "sorted", "min", "max",
        "first", "last", "keys", "values", "insert", "remove", "removeValue", "removeFirst", "removeLast", "removeAll", "append",
        "toggle", "union", "intersection", "subtracting", "symmetricDifference", "isSubset", "isSuperset", "isDisjoint",
        "isStrictSubset", "isStrictSuperset", "formUnion", "formIntersection", "formSymmetricDifference", "subtract", "prefix",
        "suffix", "dropFirst", "dropLast", "reversed", "randomElement", "random", "indices", "enumerated", "mapValues",
        "updateValue", "swapAt", "shuffled", "shuffle", "lowerBound", "upperBound", "rawValue", "allCases", "hash", "hashValue",
        "description", "debugDescription", "makeIterator", "next", "underestimatedCount", "startIndex", "endIndex", "index",
        "formIndex", "distance", "lazy", "firstIndex", "lastIndex", "elementsEqual", "starts", "forEach", "joined", "split",
        "popFirst", "popLast", "magnitude", "negate", "signum", "isMultiple", "quotientAndRemainder", "appendInterpolation",
        "appendLiteral", "callAsFunction", "subscript", "init", "some", "none", "unsafelyUnwrapped", "Element", "Index",
        "Iterator", "SubSequence", "Indices", "Keys", "Values", "abs", "assert", "makeAsyncIterator",
        // A result builder's closure calls these without the word being written.
        "buildBlock", "buildExpression", "buildOptional", "buildEither", "buildArray", "buildLimitedAvailability",
        "buildFinalResult", "buildPartialBlock", "buildIf", "buildDo"
    ]

    /// Argument labels Swift writes itself, at a call the author never writes: literals, interpolation, raw values,
    /// coding, property wrappers and `@dynamicMemberLookup`.
    static let compilerLabels: Set<String> = [
        "arrayLiteral", "dictionaryLiteral", "integerLiteral", "floatLiteral", "booleanLiteral", "nilLiteral", "stringLiteral",
        "unicodeScalarLiteral", "extendedGraphemeClusterLiteral", "stringInterpolation", "literalCapacity", "interpolationCount",
        "rawValue", "from", "to", "into", "dynamicMember", "wrappedValue", "projectedValue"
    ]

    /// Underscored attributes that change no lookup and no witness: `@_spi` limits who sees a declaration, and
    /// `@_disfavoredOverload` only makes a declaration lose to the others.
    static let harmlessUnderscored: Set<String> = ["_spi", "_disfavoredOverload", "_documentation", "_implementationOnly"]

    /// `A.B.C` as `["A", "B", "C"]`, or nil for a type that is not a dotted name.
    static func path(_ type: TypeSyntax) -> [String]? {
        var names: [String] = []
        var rest = type
        while let member = rest.as(MemberTypeSyntax.self) {
            names.append(Name.unescaped(member.name.text))
            rest = member.baseType
        }
        guard let root = rest.as(IdentifierTypeSyntax.self) else { return nil }
        names.append(Name.unescaped(root.name.text))
        return names.reversed()
    }

    /// The dotted path of every struct, enum, class, actor and protocol a file declares, nested ones too: `NS.P` for
    /// `enum NS { struct P {} }` and for `extension NS { struct P {} }`. A `typealias` is not among them.
    static func nominalPaths(_ tree: SourceFileSyntax) -> Set<String> { declarations(tree).paths }

    /// `nominalPaths`, and the path of each struct with its attributes, to find the models among them.
    static func declarations(_ tree: SourceFileSyntax) -> (paths: Set<String>, structs: [(path: String, attributes: Set<String>)]) {
        var paths: Set<String> = []
        var structs: [(path: String, attributes: Set<String>)] = []
        func visit(_ item: some SyntaxProtocol, _ prefix: [String]) {
            if let conditional = item.as(IfConfigDeclSyntax.self) {
                for clause in conditional.clauses {
                    switch clause.elements {
                    case .statements(let items): for inner in items { visit(inner.item, prefix) }
                    case .decls(let members): for member in members { visit(member.decl, prefix) }
                    default: break
                    }
                }
            } else if let extended = item.as(ExtensionDeclSyntax.self) {
                guard let path = Self.path(extended.extendedType) else { return }
                for member in extended.memberBlock.members { visit(member.decl, prefix + path) }
            } else if let named = item.asProtocol(NamedDeclSyntax.self), let group = item.asProtocol(DeclGroupSyntax.self),
                item.is(StructDeclSyntax.self) || item.is(EnumDeclSyntax.self) || item.is(ClassDeclSyntax.self)
                    || item.is(ActorDeclSyntax.self) || item.is(ProtocolDeclSyntax.self) {
                let path = prefix + [Name.unescaped(named.name.text)]
                paths.insert(path.joined(separator: "."))
                if let declared = item.as(StructDeclSyntax.self) {
                    let names = declared.attributes.compactMap { $0.as(AttributeSyntax.self).flatMap(attributeName) }
                    structs.append((path.joined(separator: "."), Set(names)))
                }
                for member in group.memberBlock.members { visit(member.decl, path) }
            }
        }
        for statement in tree.statements { visit(statement.item, []) }
        return (paths, structs)
    }

    /// The nested types `@TLAModel` writes in every model: its own enums and structs, or SwiftTLA's (`SystemMachine`,
    /// `EmptyModelConfiguration`), none of them a standard type or a protocol a standard type adopts.
    static let generatedTypes: Set<String> = ["Action", "Machine", "State", "Configuration"]

    /// Every module a file imports, also inside `#if`.
    static func imports(in tree: SourceFileSyntax) -> Set<String> {
        final class Imports: SyntaxVisitor {
            var found: Set<String> = []
            override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
                found.insert(node.path.trimmedDescription)
                return .skipChildren
            }
        }
        let imports = Imports(viewMode: .sourceAccurate)
        imports.walk(tree)
        return imports.found
    }

    /// What every Swift file of the module (and of the libraries it may import) declares and writes, so that an
    /// extension in one file is judged by what the others read.
    struct Module {
        /// The dotted paths of the types the gated target declares (`nominalPaths`). A dependency's types are not among
        /// them: a dependency the gate does not admit can make `Array` adopt its protocol.
        var nominal: Set<String> = []
        /// Every `typealias` by its bare name, in any file. Two aliases can share a name in different scopes, so each name
        /// keeps all of its targets.
        var aliases: [String: [TypeSyntax]] = [:]
        /// The names of every `typealias` and `associatedtype`: a dotted name through one of them can be another module's type.
        var aliasNames: Set<String> = []
        /// `standardWords`, `ExpansionWords.words` and every name written in the code the gate reads: a member, a key path, a type,
        /// a bare reference.
        private(set) var words = ClosedWorld.standardWords.union(ExpansionWords.words)
        /// Every argument label written in the code the gate reads.
        private(set) var labels: Set<String> = []
        /// Whether that code names an initializer without calling it (`Set.init`), or gives a trailing closure to a call
        /// that can be an initializer or a subscript: then Swift can pick an initializer without matching its labels.
        private(set) var unlabeledInit = false
        private var macroNames: Set<String> = []
        private var marked: [(path: String, attributes: Set<String>)] = []
        private var files: [(attributes: Set<String>, all: Written, declarations: Written)] = []

        /// A library is read whole. A source file of the target is read whole when it holds a model; otherwise the gate
        /// reads only its types (records, shared enums, `@TLALibrary` enums), not its free functions and globals, so
        /// those do not count: `func f(_ d: Date) -> Int { d.shortDescription.count }` gives no subset word a meaning.
        mutating func add(_ tree: SourceFileSyntax, declaring: Bool) {
            if declaring {
                let declared = ClosedWorld.declarations(tree)
                nominal.formUnion(declared.paths)
                marked += declared.structs
            }
            let all = Written(viewMode: .sourceAccurate)
            all.walk(tree)
            aliases.merge(all.aliases) { $0 + $1 }
            aliasNames.formUnion(all.aliases.keys)
            aliasNames.formUnion(all.associated)
            guard declaring else { return read(all) }
            macroNames.formUnion(all.macros)
            let declarations = Written(viewMode: .sourceAccurate)
            func types(_ item: some SyntaxProtocol) {
                if let conditional = item.as(IfConfigDeclSyntax.self) {
                    for clause in conditional.clauses {
                        switch clause.elements {
                        case .statements(let items): for inner in items { types(inner.item) }
                        case .decls(let members): for member in members { types(member.decl) }
                        default: break
                        }
                    }
                } else if item.is(DeclSyntax.self), !item.is(FunctionDeclSyntax.self), !item.is(VariableDeclSyntax.self) {
                    declarations.walk(item)
                }
            }
            for statement in tree.statements { types(statement.item) }
            files.append((all.attributes, all, declarations))
        }

        /// Call once every file is added: a file holds a model when it uses a model macro, which any file may declare.
        mutating func finish() {
            let models = Gate.builtInModels.union(macroNames)
            for model in marked where !model.attributes.isDisjoint(with: models) {
                for name in ClosedWorld.generatedTypes { nominal.insert(model.path + "." + name) }
            }
            marked = []
            for file in files { read(file.attributes.isDisjoint(with: models) ? file.declarations : file.all) }
            files = []
        }

        private mutating func read(_ written: Written) {
            words.formUnion(written.words)
            labels.formUnion(written.labels)
            unlabeledInit = unlabeledInit || written.unlabeledInit
        }

        fileprivate final class Written: SyntaxVisitor {
            var aliases: [String: [TypeSyntax]] = [:]
            var associated: Set<String> = []
            var macros: Set<String> = []
            var attributes: Set<String> = []
            var words: Set<String> = []
            var labels: Set<String> = []
            var unlabeledInit = false
            override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
                aliases[Name.unescaped(node.name.text), default: []].append(node.initializer.value)
                return .visitChildren
            }
            override func visit(_ node: AssociatedTypeDeclSyntax) -> SyntaxVisitorContinueKind {
                associated.insert(Name.unescaped(node.name.text))
                return .visitChildren
            }
            override func visit(_ node: MacroDeclSyntax) -> SyntaxVisitorContinueKind {
                macros.insert(node.name.text)
                return .visitChildren
            }
            override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
                if let name = attributeName(node) { attributes.insert(name) }
                return .visitChildren
            }
            override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
                let name = Name.unescaped(node.declName.baseName.text)
                words.insert(name)
                if name == "init", node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id != node.id {
                    unlabeledInit = true
                }
                return .visitChildren
            }
            override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
                words.insert(Name.unescaped(node.baseName.text))
                return .visitChildren
            }
            override func visit(_ node: KeyPathPropertyComponentSyntax) -> SyntaxVisitorContinueKind {
                words.insert(Name.unescaped(node.declName.baseName.text))
                return .visitChildren
            }
            override func visit(_ node: MemberTypeSyntax) -> SyntaxVisitorContinueKind {
                words.insert(Name.unescaped(node.name.text))
                return .visitChildren
            }
            override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
                words.insert(Name.unescaped(node.name.text))
                return .visitChildren
            }
            override func visit(_ node: LabeledExprSyntax) -> SyntaxVisitorContinueKind {
                if let label = node.label { labels.insert(Name.unescaped(label.text)) }
                return .visitChildren
            }
            override func visit(_ node: MultipleTrailingClosureElementSyntax) -> SyntaxVisitorContinueKind {
                labels.insert(Name.unescaped(node.label.text))
                return .visitChildren
            }
            override func visit(_ node: DeclNameArgumentSyntax) -> SyntaxVisitorContinueKind {
                labels.insert(Name.unescaped(node.name.text))
                return .visitChildren
            }
            /// A trailing closure can fill a labeled parameter without its label. Only a method called on a value
            /// (`s.allSatisfy { ... }`) cannot be an initializer.
            override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
                if node.trailingClosure != nil || !node.additionalTrailingClosures.isEmpty {
                    let method = node.calledExpression.as(MemberAccessExprSyntax.self)
                    func lower(_ text: String?) -> Bool { text?.first.map { $0.isLowercase || $0 == "$" || $0 == "_" } ?? false }
                    let onValue = method.map { access in
                        access.declName.baseName.text != "init" && lower(access.declName.baseName.text)
                            && lower(access.base?.firstToken(viewMode: .sourceAccurate)?.text)
                    } ?? false
                    if !onValue { unlabeledInit = true }
                }
                return .visitChildren
            }
            override func visit(_ node: SubscriptCallExprSyntax) -> SyntaxVisitorContinueKind {
                if node.trailingClosure != nil || !node.additionalTrailingClosures.isEmpty { unlabeledInit = true }
                return .visitChildren
            }
        }
    }

    let file: String
    let hasModel: Bool
    var module = Module()
    var libraries: Set<String> = []
    var modelNames = Gate.builtInModels
    private(set) var refusals: [Refusal] = []

    private func span(_ node: some SyntaxProtocol) -> SourceSpan {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        return SourceSpan(file: file, utf8: start..<max(start, node.endPositionBeforeTrailingTrivia.utf8Offset))
    }

    private mutating func refuse(_ node: some SyntaxProtocol, _ message: String) {
        refusals.append(Refusal(message: message, span: span(node)))
    }

    /// Every `typealias` of the file by its bare name, wherever it is written.
    private(set) var aliases: [String: [TypeSyntax]] = [:]
    /// Whether the file imports only SwiftTLA and the libraries the gate admits.
    private(set) var clean = true
    /// The types this file declares (`nominalPaths`).
    private var here: Set<String> = []

    private final class Declarations: SyntaxVisitor {
        var models: [AttributeSyntax] = []
        var modelNames: Set<String> = []
        /// The enums marked `@Outputs`, wherever they are written.
        var outputs: [EnumDeclSyntax] = []
        override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
            if let name = attributeName(node), modelNames.contains(name) { models.append(node) }
            if attributeName(node) == Vocabulary.outputs, node.arguments == nil,
               let enumeration = node.parent?.parent?.as(EnumDeclSyntax.self) {
                outputs.append(enumeration)
            }
            return .visitChildren
        }

        var found: [String: [TypeSyntax]] = [:]
        override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
            found[Name.unescaped(node.name.text), default: []].append(node.initializer.value)
            return .visitChildren
        }

        /// Underscored attributes, wherever they are written.
        var underscored: [AttributeSyntax] = []
        /// Types named like a standard type, wherever they are declared.
        var standardNamed: [TokenSyntax] = []
        /// `attributeName` reads the name without backticks: `` @`_exported` `` is `@_exported`. `@_implements` has a rule
        /// of its own (`Implements`), which names the member it stands in for.
        override func visitPost(_ node: AttributeSyntax) {
            if let name = attributeName(node), name.hasPrefix("_"), name != "_implements",
               !ClosedWorld.harmlessUnderscored.contains(name) {
                underscored.append(node)
            }
        }
        private func declares(_ name: TokenSyntax) {
            let text = Name.unescaped(name.text)
            if ClosedWorld.standardTypes.contains(text) || ClosedWorld.literalTypes[text] != nil { standardNamed.append(name) }
        }
        override func visitPost(_ node: StructDeclSyntax) { declares(node.name) }
        override func visitPost(_ node: EnumDeclSyntax) { declares(node.name) }
        override func visitPost(_ node: ClassDeclSyntax) { declares(node.name) }
        override func visitPost(_ node: ActorDeclSyntax) { declares(node.name) }
        override func visitPost(_ node: ProtocolDeclSyntax) { declares(node.name) }
    }

    mutating func scan(_ tree: SourceFileSyntax, models: Set<SyntaxIdentifier> = []) {
        let all = Declarations(viewMode: .sourceAccurate)
        all.modelNames = modelNames
        all.walk(tree)
        aliases = all.found
        here = Self.nominalPaths(tree)
        clean = Self.imports(in: tree).isSubset(of: Self.modules.union(libraries))
        // `@_exported import` makes another module's members visible in every file, also under MemberImportVisibility.
        for attribute in all.underscored {
            let name = attributeName(attribute) ?? attribute.attributeName.trimmedDescription
            refuse(attribute, "`@\(name)` is not in the subset: an underscored attribute "
                + "can change which declaration Swift calls for a standard word or which members every file sees.")
        }
        // A type named `Set` at file scope is the `Set` of every file of the module.
        for name in all.standardNamed {
            refuse(name, "A type named `\(Name.unescaped(name.text))` replaces the standard one for every model in the module.")
        }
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
        // `@_implements` lets a member with any name stand in for `==`, `hash(into:)` or `hashValue`, so the
        // fingerprint search would merge states the mathematics tells apart.
        let implements = Implements(viewMode: .sourceAccurate)
        implements.walk(tree)
        for (attribute, owner, member) in implements.found {
            refuse(attribute, Self.handWritten(owner: owner, member: member, through: " through `@_implements`"))
        }
    }

    static func handWritten(owner: String, member: String, through: String = "") -> String {
        "`\(owner)` has a hand-written `\(member)`\(through); remove it and let Swift synthesize it."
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
            } else if next.id != type.id {
                // A base that is not a name, such as `[Int].Index`.
                return standard(next, seen) ?? type.trimmedDescription
            } else if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
                only.firstName == nil {
                // `(Set<Int>)` is `Set<Int>`.
                return standard(only.type, seen)
            } else {
                // A function, a composition or a tuple: no standard type, and no type an extension can name.
                return nil
            }
        }
        if names.last == "Swift" { return names.first }
        // `IntegerLiteralType` and the others are Swift's own aliases of standard types.
        if names.count == 1, let name = names.first, let literal = Self.literalTypes[name] { return literal }
        for name in names {
            if Self.standardTypes.contains(name) { return name }
            guard !seen.contains(name) else { continue }
            for target in (aliases[name] ?? []) + (module.aliases[name] ?? []) {
                if let reached = standard(target, seen.union([name])) { return reached }
            }
        }
        return nil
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
            if Self.standardTypes.contains(name) || Self.literalTypes[name] != nil {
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
            marks(in: extended.memberBlock.members)
            let name = extended.extendedType.trimmedDescription
            let named = extended.extendedType.is(IdentifierTypeSyntax.self) || extended.extendedType.is(MemberTypeSyntax.self)
            if let reached = standard(extended.extendedType) {
                let through = reached == name ? "" : ", which is `\(reached)`,"
                refuse(
                    extended.extendedType,
                    "An extension of `\(name)`\(through) can give a standard word another meaning for every model in the module.")
            } else if !named {
                refuse(extended.extendedType, "An extension names the type it extends, in the subset.")
            } else {
                let path = Self.path(extended.extendedType)
                let ours = declaredHere(extended.extendedType)
                if !ours { foreign(extended, name: name) }
                if let adopted = extended.inheritanceClause {
                    if !ours {
                        refuse(adopted, "`\(name)` \(Self.elsewhere); it can be another module's name for a standard type "
                            + "(`[Int]`, `Set<Int>`), and this conformance would give that type the members of the protocols "
                            + "it adopts where a model writes a standard word. \(Self.instead)")
                    } else if !clean, path.map({ here.contains($0.joined(separator: ".")) }) != true {
                        refuse(adopted, "This file imports a module besides SwiftTLA, so Swift can take this conformance's "
                            + "`==`, `hash` or `<` from that module's protocol extensions while the gate reads the ones Swift "
                            + "writes. Declare the conformance in a file that imports only SwiftTLA.")
                    }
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

    /// Whether the module itself declares the extended type: the whole dotted name is a struct, enum, class, actor or
    /// protocol declared in the target, and no part of it is also the name of a `typealias` or an `associatedtype`
    /// (`enum NS { typealias P = CustomDebugStringConvertible }` makes `NS.P` another module's protocol).
    private func declaredHere(_ type: TypeSyntax) -> Bool {
        guard let path = Self.path(type) else { return false }
        return module.nominal.contains(path.joined(separator: ".")) && module.aliasNames.isDisjoint(with: path)
    }

    private static let elsewhere = "is not declared in this module, so the gate cannot tell whether `Array`, `Set`, `Dictionary`, "
        + "`Bool` or `Int` adopt it, as they adopt `CustomDebugStringConvertible`"
    private static let instead = "Write a function of your own with a name the subset does not use, or move the extension to a "
        + "target that the SwiftTLAGate plugin does not check."

    /// An initializer or subscript that Swift can pick only at a call that writes one of its labels: a parameter with no
    /// default, not variadic, whose label no code the gate reads writes and Swift never writes itself. A call can leave
    /// that label out only with a trailing closure or by naming `T.init` without calling it, so neither may appear.
    private func needsUnwrittenLabel(_ parameters: FunctionParameterListSyntax, isSubscript: Bool) -> Bool {
        guard !module.unlabeledInit else { return false }
        return parameters.contains { parameter in
            // A subscript's parameter has a label only when it is written twice: `subscript(seat seat: Int)`.
            guard !isSubscript || parameter.secondName != nil else { return false }
            let label = Name.unescaped(parameter.firstName.text)
            return label != "_" && parameter.defaultValue == nil && parameter.ellipsis == nil
                && !module.labels.contains(label) && !Self.compilerLabels.contains(label) && !ExpansionWords.labels.contains(label)
        }
    }

    /// An extension of a type from another module. The gate cannot see whether that type is a protocol that `Array`, `Set`,
    /// `Bool` or `Int` adopt (`CustomDebugStringConvertible`, `Encodable`, ...) or an alias of one (`CBool`), so it treats it
    /// as one: a member Swift could pick where code the gate reads, or code SwiftTLA's macros write, uses the member's name
    /// is refused. A `where` clause or generic arguments only narrow which types get the members, so they change nothing
    /// that the names do not decide (`extension Result where Success == Model { func get() }` is refused for `get`, which
    /// the expansion calls on the model it loads).
    private mutating func foreign(_ extended: ExtensionDeclSyntax, name: String) {
        let elsewhere = Self.elsewhere, instead = Self.instead
        func check(_ list: MemberBlockItemListSyntax) {
            for member in list {
                if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
                    for clause in conditional.clauses {
                        if case .decls(let inner)? = clause.elements { check(inner) }
                    }
                    continue
                }
                var names: [(String, Syntax)] = []
                if let function = member.decl.as(FunctionDeclSyntax.self) {
                    names = [(function.name.text, Syntax(function.name))]
                } else if let variable = member.decl.as(VariableDeclSyntax.self) {
                    names = variable.bindings.compactMap { binding in
                        binding.pattern.as(IdentifierPatternSyntax.self).map { ($0.identifier.text, Syntax($0.identifier)) }
                    }
                } else if let initializer = member.decl.as(InitializerDeclSyntax.self) {
                    if needsUnwrittenLabel(initializer.signature.parameterClause.parameters, isSubscript: false) { continue }
                    names = [("init", Syntax(initializer.initKeyword))]
                } else if let script = member.decl.as(SubscriptDeclSyntax.self) {
                    if needsUnwrittenLabel(script.parameterClause.parameters, isSubscript: true) { continue }
                    names = [("subscript", Syntax(script.subscriptKeyword))]
                } else if let type = member.decl.asProtocol(NamedDeclSyntax.self) {
                    names = [(type.name.text, Syntax(type.name))]
                }
                for (word, place) in names where module.words.contains(Name.unescaped(word)) {
                    if word == "init" || word == "subscript" {
                        refuse(place, "`\(name)` \(elsewhere); if it does, Swift can call this extension's `\(word)` where a "
                            + "model writes a standard one, while the gate reads the standard meaning. Give it a parameter with "
                            + "no default and a label that no model writes, as in `init(host: String)`, or move the extension "
                            + "to a target that the SwiftTLAGate plugin does not check.")
                        continue
                    }
                    refuse(place, "`\(name)` \(elsewhere); if it does, Swift can call this extension's "
                        + "`\(Name.unescaped(word))` where a model writes that standard word, while the gate reads the standard "
                        + "meaning. \(instead)")
                }
            }
        }
        check(extended.memberBlock.members)
    }

    /// The model marks on an extension's members. Nothing reads them there.
    private mutating func marks(in list: MemberBlockItemListSyntax) {
        for member in list {
            if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
                for clause in conditional.clauses {
                    if case .decls(let inner)? = clause.elements { marks(in: inner) }
                }
                continue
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
                refuse(function.name, Self.handWritten(owner: owner, member: spelled))
            } else if let variable = member.decl.as(VariableDeclSyntax.self) {
                for binding in variable.bindings {
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                    guard ["hashValue", "allCases"].contains(name.spelling) else { continue }
                    refuse(name, Self.handWritten(owner: owner, member: name.spelling))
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
