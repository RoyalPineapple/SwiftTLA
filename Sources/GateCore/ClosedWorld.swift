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
    static let modules: Set<String> = ["SwiftTLA", "SwiftTLATesting", "SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLAStandardLibraries"]

    let file: String
    let hasModel: Bool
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
            refuse(attribute, Self.handWritten(owner: owner, member: member, through: " through `@_implements`"))
        }
    }

    static func handWritten(owner: String, member: String, through: String = "") -> String {
        "`\(owner)` has a hand-written `\(member)`\(through); remove it and let Swift synthesize it."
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
            if Self.standardTypes.contains(name) || Self.literalTypes.contains(name) {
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
