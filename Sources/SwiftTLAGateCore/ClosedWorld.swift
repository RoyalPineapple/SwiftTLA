import SwiftSyntax
import SwiftTLACheckedModel

/// The reader sees only syntax, so it knows which operation Swift runs only while the standard
/// words keep their standard meaning. These declarations can change that meaning without any
/// change at the place a model uses the word, so a file that goes through the gate may not
/// hold them.
struct ClosedWorld {
    /// Standard types whose members the subset gives a meaning to.
    static let standardTypes: Set<String> = [
        "Int", "Bool", "String", "Set", "Array", "Dictionary", "Optional", "Range", "ClosedRange", "Sequence", "Collection",
        "BidirectionalCollection", "RandomAccessCollection", "MutableCollection", "RangeReplaceableCollection", "SetAlgebra",
        "Equatable", "Hashable", "Comparable", "CaseIterable", "BinaryInteger", "FixedWidthInteger", "SignedInteger", "Numeric",
        "AdditiveArithmetic", "ExpressibleByIntegerLiteral", "ExpressibleByArrayLiteral", "ExpressibleByDictionaryLiteral",
        "ExpressibleByStringLiteral", "ExpressibleByBooleanLiteral", "ExpressibleByNilLiteral"
    ]
    /// Names the compiler asks for when it gives a literal its type.
    static let literalTypes: Set<String> = [
        "IntegerLiteralType", "BooleanLiteralType", "StringLiteralType", "FloatLiteralType", "ExtendedGraphemeClusterLiteralType",
        "UnicodeScalarLiteralType"
    ]
    static let freeWords: Set<String> = ["min", "max", "abs"]
    /// What Swift writes itself for a value type; a hand-written one may disagree with the mathematics.
    static let synthesized: Set<String> = ["==", "<", "hash", "hashValue", "allCases", "~="]
    static let modules: Set<String> = ["SwiftTLA", "SwiftTLATesting", "SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLAStandardLibraries"]

    let file: String
    let hasModel: Bool
    private(set) var refusals: [Refusal] = []

    private func span(_ node: some SyntaxProtocol) -> SourceSpan {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        return SourceSpan(file: file, utf8: start..<max(start, node.endPositionBeforeTrailingTrivia.utf8Offset))
    }

    private mutating func refuse(_ node: some SyntaxProtocol, _ message: String) {
        refusals.append(Refusal(message: message, span: span(node)))
    }

    mutating func scan(_ tree: SourceFileSyntax) {
        for item in tree.statements { scan(item.item, inExtension: false) }
    }

    private mutating func scan(_ node: some SyntaxProtocol, inExtension: Bool) {
        if let alias = node.as(TypeAliasDeclSyntax.self) {
            let name = alias.name.text
            if Self.standardTypes.contains(name) || Self.literalTypes.contains(name) {
                refuse(alias.name, "`typealias \(name)` changes what a standard name means for every model in the module.")
            }
        } else if let fileImport = node.as(ImportDeclSyntax.self) {
            let name = fileImport.path.trimmedDescription
            if hasModel, !Self.modules.contains(name) {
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
            let name = extended.extendedType.as(IdentifierTypeSyntax.self)?.name.text ?? extended.extendedType.trimmedDescription
            let sugared =
                extended.extendedType.is(ArrayTypeSyntax.self) || extended.extendedType.is(DictionaryTypeSyntax.self)
                || extended.extendedType.is(OptionalTypeSyntax.self)
            if sugared || Self.standardTypes.contains(name) {
                refuse(extended.extendedType, "An extension of `\(name)` can give a standard word another meaning for every model in the module.")
            } else {
                members(of: extended.memberBlock, owner: name)
            }
        } else if let type = node.as(StructDeclSyntax.self) {
            members(of: type.memberBlock, owner: type.name.text)
        } else if let type = node.as(EnumDeclSyntax.self) {
            members(of: type.memberBlock, owner: type.name.text)
        }
    }

    /// A value type in a file with models keeps the equality, hashing and case list Swift writes.
    private mutating func members(of block: MemberBlockSyntax, owner: String) {
        for member in block.members {
            if let function = member.decl.as(FunctionDeclSyntax.self), Self.synthesized.contains(function.name.text) {
                refuse(function.name, "`\(owner)` keeps the `\(function.name.text)` Swift writes for it; a hand-written one is not in the subset.")
            } else if let variable = member.decl.as(VariableDeclSyntax.self) {
                for binding in variable.bindings {
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                    guard Self.synthesized.contains(name.text) else { continue }
                    refuse(name, "`\(owner)` keeps the `\(name.text)` Swift writes for it; a hand-written one is not in the subset.")
                }
            } else {
                scan(member.decl, inExtension: true)
            }
        }
    }
}
