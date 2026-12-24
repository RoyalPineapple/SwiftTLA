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
    static let synthesized: Set<String> = ["==", "<", "hash", "hashValue", "allCases", "~="]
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
        "Iterator", "SubSequence", "Indices", "Keys", "Values"
    ]

    /// What every Swift file of the module (and of the libraries it may import) declares and writes, so that an
    /// extension in one file is judged by what the others read.
    struct Module {
        /// The types the gated target declares at file scope; a nested one is reached through one of these. A dependency's
        /// types are not among them: a dependency the gate does not admit can make `Array` adopt its protocol.
        var types: Set<String> = []
        /// Every `typealias` by its bare name, in any file.
        var aliases: [String: TypeSyntax] = [:]
        /// `standardWords` and every member name written in the sources.
        var words = ClosedWorld.standardWords

        mutating func add(_ tree: SourceFileSyntax, declaring: Bool) {
            func top(_ item: some SyntaxProtocol) {
                if let conditional = item.as(IfConfigDeclSyntax.self) {
                    for clause in conditional.clauses {
                        switch clause.elements {
                        case .statements(let items): for inner in items { top(inner.item) }
                        case .decls(let members): for member in members { top(member.decl) }
                        default: break
                        }
                    }
                } else if let named = item.asProtocol(NamedDeclSyntax.self),
                    item.is(StructDeclSyntax.self) || item.is(EnumDeclSyntax.self) || item.is(ClassDeclSyntax.self)
                        || item.is(ActorDeclSyntax.self) || item.is(ProtocolDeclSyntax.self) {
                    types.insert(Name.unescaped(named.name.text))
                }
            }
            if declaring { for statement in tree.statements { top(statement.item) } }
            let written = Written(viewMode: .sourceAccurate)
            written.walk(tree)
            aliases.merge(written.aliases) { first, _ in first }
            words.formUnion(written.words)
        }

        private final class Written: SyntaxVisitor {
            var aliases: [String: TypeSyntax] = [:]
            var words: Set<String> = []
            override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
                aliases[node.name.text] = node.initializer.value
                return .visitChildren
            }
            override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
                words.insert(Name.unescaped(node.declName.baseName.text))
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
    private(set) var aliases: [String: TypeSyntax] = [:]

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

        var found: [String: TypeSyntax] = [:]
        override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
            found[node.name.text] = node.initializer.value
            return .visitChildren
        }
    }

    mutating func scan(_ tree: SourceFileSyntax, models: Set<SyntaxIdentifier> = []) {
        let all = Declarations(viewMode: .sourceAccurate)
        all.modelNames = modelNames
        all.walk(tree)
        aliases = all.found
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
        // `IntegerLiteralType` and the others are Swift's own aliases of standard types.
        if names.count == 1, let name = names.first, let literal = Self.literalTypes[name] { return literal }
        for name in names {
            if Self.standardTypes.contains(name) { return name }
            if !seen.contains(name), let target = aliases[name] ?? module.aliases[name],
               let reached = standard(target, seen.union([name])) { return reached }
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
                refuse(alias.name, "`typealias \(name)` changes what a standard name means for every model in the module.")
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
                if !declaredHere(extended.extendedType) { foreign(extended, name: name) }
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
        }
    }

    /// Whether the module itself declares the extended type, at file scope or inside one it declares there.
    private func declaredHere(_ type: TypeSyntax) -> Bool {
        var root = type
        while let member = root.as(MemberTypeSyntax.self) { root = member.baseType }
        guard let name = root.as(IdentifierTypeSyntax.self)?.name.text, name != "Swift" else { return false }
        return module.types.contains(Name.unescaped(name))
    }

    /// An extension of a type from another module. The gate cannot see whether that type is a protocol that `Array`, `Set`,
    /// `Bool` or `Int` adopt (`CustomDebugStringConvertible`, `Encodable`, ...) or an alias of one (`CBool`), so it treats it
    /// as one: a member Swift would pick over the standard one where a model writes the word is refused, and so is a
    /// `where` clause, whose only use is to reach particular adopters.
    private mutating func foreign(_ extended: ExtensionDeclSyntax, name: String) {
        let elsewhere = "is not declared in this module, so the gate cannot tell whether `Array`, `Set`, `Dictionary`, `Bool` or `Int` "
            + "adopt it, as they adopt `CustomDebugStringConvertible`"
        let instead = "Write a function of your own with a name the subset does not use, or move the extension to a target "
            + "that the SwiftTLAGate plugin does not check."
        if let clause = extended.genericWhereClause {
            refuse(clause, "`\(name)` \(elsewhere); this `where` clause picks out the types that get the extension's members, "
                + "and the gate would still read their standard words with the standard meaning. \(instead)")
            return
        }
        if let generic = extended.extendedType.as(IdentifierTypeSyntax.self)?.genericArgumentClause {
            refuse(generic, "`\(name)` \(elsewhere); these generic arguments pick out the types that get the extension's members. "
                + instead)
            return
        }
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
                    names = [("init", Syntax(initializer.initKeyword))]
                } else if let script = member.decl.as(SubscriptDeclSyntax.self) {
                    names = [("subscript", Syntax(script.subscriptKeyword))]
                } else if let type = member.decl.asProtocol(NamedDeclSyntax.self) {
                    names = [(type.name.text, Syntax(type.name))]
                }
                for (word, place) in names where module.words.contains(Name.unescaped(word)) {
                    let what = word == "init" || word == "subscript" ? "an `\(word)`" : "`\(Name.unescaped(word))`"
                    refuse(place, "`\(name)` \(elsewhere); if it does, Swift can call this extension's \(what) where a model "
                        + "writes that standard word, while the gate reads the standard meaning. \(instead)")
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

    private mutating func members(_ list: MemberBlockItemListSyntax, owner: String) {
        for member in list {
            if let conditional = member.decl.as(IfConfigDeclSyntax.self) {
                for clause in conditional.clauses {
                    if case .decls(let inner)? = clause.elements { members(inner, owner: owner) }
                }
            } else if let function = member.decl.as(FunctionDeclSyntax.self), Self.synthesized.contains(function.name.text) {
                if ["hash", "=="].contains(function.name.text), !Gate.mayDefineIdentity(function) { continue }
                refuse(function.name, "`\(owner)` keeps the `\(function.name.text)` Swift writes for it; a hand-written one is not in the subset.")
            } else if let variable = member.decl.as(VariableDeclSyntax.self) {
                for binding in variable.bindings {
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                    guard ["hashValue", "allCases"].contains(name.text) else { continue }
                    refuse(name, "`\(owner)` keeps the `\(name.text)` Swift writes for it; a hand-written one is not in the subset.")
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

    private static func canNameNominalType(_ type: TypeSyntax) -> Bool {
        switch type.kind {
        case .arrayType, .dictionaryType, .functionType, .metatypeType, .optionalType, .implicitlyUnwrappedOptionalType:
            return false
        default:
            return true
        }
    }
}
