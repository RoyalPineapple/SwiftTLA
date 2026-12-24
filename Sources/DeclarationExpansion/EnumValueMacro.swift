import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport

public protocol FiniteEnumExpansion: MemberMacro, ExtensionMacro {}
extension FiniteEnumExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let enumDeclaration = declaration.as(EnumDeclSyntax.self) else {
            throw ModelMacroError.emptyFiniteEnum
        }
        let cases = enumDeclaration.memberBlock.members.flatMap {
            $0.decl.as(EnumCaseDeclSyntax.self)?.elements.map(\.name.text) ?? []
        }
        guard let firstCase = cases.first else {
            throw ModelMacroError.emptyFiniteEnum
        }
        let finiteValues = cases.map { ".\($0)" }.joined(separator: ", ")
        let memberNames = Set(enumDeclaration.memberBlock.members.flatMap {
            $0.decl.as(VariableDeclSyntax.self)?.bindings.compactMap {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            } ?? []
        })
        let functionNames = Set(enumDeclaration.memberBlock.members.compactMap {
            $0.decl.as(FunctionDeclSyntax.self)?.name.text
        })
        // Every finite enum is a formal collection element: its cases are distinct formal values, so
        // its identity is its case index.
        let inheritedNames = SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause)
        let declaresIdentity = inheritedNames.contains("FormalCollectionElement")
            || SourceDeclarationTypes.infersFiniteEnumConformance(inheritedNames)
        // Static stored properties are unavailable in generic types; the formal identity of such an
        // enum stays the library's default.
        let precomputes = enumDeclaration.genericParameterClause == nil && !context.lexicalContext.contains {
            $0.asProtocol(WithGenericParametersSyntax.self)?.genericParameterClause != nil
        }
        let branches = cases.enumerated().map { "case .\($0.element): return \($0.offset)" }.joined(separator: "\n")
        let runtime = "SwiftTLA._NativeMachineOperations"
        var members: [DeclSyntax] = []
        if declaresIdentity || precomputes {
            members.append("private var _formalSetIndex: \(raw: runtime).CaseIndex { switch self { \(raw: branches) } }")
            // The machine stores these cases in Swift `Set` and `Dictionary`: declaring the witnesses Swift would
            // synthesize makes a hand-written `==` or `hash(into:)` anywhere in the module an invalid redeclaration.
            if !functionNames.contains("==") && !functionNames.contains("hash") {
                members += [
                    "public static func == (lhs: Self, rhs: Self) -> \(raw: runtime).Equality { lhs._formalSetIndex == rhs._formalSetIndex }",
                    "public func hash(into hasher: inout \(raw: runtime).StateHasher) { hasher.combine(_formalSetIndex) }"
                ]
            }
        }
        if declaresIdentity {
            members += [
                "public static func equal(_ lhs: Self, _ rhs: Self) -> \(raw: runtime).Equality { lhs._formalSetIndex == rhs._formalSetIndex }",
                "public static func hash(_ value: Self, into hasher: inout \(raw: runtime).StateHasher) { hasher.combine(value._formalSetIndex) }"
            ]
        }
        // Each case's formal value is fixed, so its canonical hash input (and, without a declared
        // identity, its formal equality class) is computed once from `tlaValue`, in case order.
        let allCases = "[\(finiteValues)] as [Self]"
        if precomputes, !functionNames.contains("_formalHash") {
            let input = "Self._formalHashInputs[value._formalSetIndex]"
            members += [
                """
                private static let _formalHashInputs: [SwiftTLA._FormalHash.Input] =
                    SwiftTLA._FormalHash.inputs(of: \(raw: allCases))
                """,
                """
                public static func _formalHash(_ value: Self, into hasher: inout \(raw: runtime).StateHasher) {
                    SwiftTLA._FormalHash.combine(\(raw: input), into: &hasher)
                }
                """
            ]
        }
        if precomputes, !declaresIdentity, !functionNames.contains("_formallyEqual") {
            let classes = "Self._formalEqualityClasses"
            members += [
                """
                private static let _formalEqualityClasses: [\(raw: runtime).CaseIndex] =
                    SwiftTLA._FormalHash.equalityClasses(of: \(raw: allCases))
                """,
                """
                public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> \(raw: runtime).Equality {
                    \(raw: classes)[lhs._formalSetIndex] == \(raw: classes)[rhs._formalSetIndex]
                }
                """
            ]
        }
        let inherited = SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause)
        if SourceDeclarationTypes.isModelValueEnum(inherited) {
            let elements = enumDeclaration.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
                .flatMap { declaration in declaration.elements.map { (element: $0, declaration: declaration) } }
            let names = elements.map {
                (swift: $0.element.name.text, formal: SourceDeclarationTypes.modelValueName(of: $0.element, in: $0.declaration))
            }
            if !memberNames.contains("tlaValue") {
                let branches = names.map { "case .\($0.swift): .constant(\(String(reflecting: $0.formal)))" }.joined(separator: "\n")
                members.append("public var tlaValue: SwiftTLA.TLAValue { switch self { \(raw: branches) } }")
            }
            if !enumDeclaration.memberBlock.members.contains(where: { $0.decl.is(InitializerDeclSyntax.self) }) {
                let branches = names.map { "case .constant(\(String(reflecting: $0.formal))): self = .\($0.swift)" }
                    .joined(separator: "\n")
                members.append("""
                    public init?(formalValue: SwiftTLA.TLAValue) {
                        switch formalValue {
                        \(raw: branches)
                        default: return nil
                        }
                    }
                    """)
            }
            if !memberNames.contains("_formalKind") {
                members.append("public static var _formalKind: SwiftTLA._FormalKind { .constant }")
            }
        }
        if !memberNames.contains("_formalKind"), !SourceDeclarationTypes.isModelValueEnum(inherited),
           let kind = finiteEnumFormalKind(enumDeclaration) {
            members.append("public static var _formalKind: SwiftTLA._FormalKind { \(raw: kind) }")
        }
        if !memberNames.contains("defaultValue") {
            members.append("public static var defaultValue: Self { .\(raw: firstCase) }")
        }
        if !memberNames.contains("finiteValues") {
            members.append("public static var finiteValues: [Self] { [\(raw: finiteValues)] }")
        }
        return members
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard SourceDeclarationTypes.infersFiniteEnumConformance(
            SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause)
        ) else { return [] }
        let inherited = SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause)
        let missing = Set(protocols.map { $0.trimmedDescription.components(separatedBy: ".").last ?? "" })
        let conformances = ["FiniteTLAValueDomain", "FormalCollectionElement", "_ModelValueEnum"]
            .filter { missing.contains($0) && ($0 != "_ModelValueEnum" || SourceDeclarationTypes.isModelValueEnum(inherited)) }
            .map { "SwiftTLA.\($0)" }
        var extensions: [ExtensionDeclSyntax] = []
        if !conformances.isEmpty {
            extensions.append(try ExtensionDeclSyntax("extension \(type): \(raw: conformances.joined(separator: ", ")) {}"))
        }
        // The compact form in the checker's queue is the case's position.
        if missing.contains("_QueuedValue"), let enumeration = declaration.as(EnumDeclSyntax.self) {
            let cases = enumeration.memberBlock.members.flatMap {
                $0.decl.as(EnumCaseDeclSyntax.self)?.elements.map(\.name.text) ?? []
            }
            let writes = cases.enumerated().map { "case .`\($0.element)`: writer._writeCase(\($0.offset))" }
            let reads = cases.enumerated().map { "case \($0.offset): return .`\($0.element)`" }
            extensions.append(try ExtensionDeclSyntax("""
            extension \(type.trimmed): SwiftTLA._QueuedValue {
                public func _queuedEncode(into writer: inout SwiftTLA._QueuedStateWriter) throws {
                    switch self {
                    \(raw: writes.joined(separator: "\n"))
                    }
                }
                public static func _queuedDecode(from reader: inout SwiftTLA._QueuedStateReader) throws -> Self {
                    switch try reader._readCase() {
                    \(raw: reads.joined(separator: "\n"))
                    default: throw SwiftTLA._QueuedStateDecodingError.malformed
                    }
                }
            }
            """))
        }
        return extensions
    }
}

/// The kind of a finite enum's formal values, read from its `tlaValue` as the model compiler reads
/// it: `.constant`, `.string` or `.integer` when every case encodes to that case of `TLAValue`.
/// Otherwise nil, and the library default. An enum that does not declare `tlaValue` in its body
/// gets nil too: a declaration in an extension would replace the encoding read here.
func finiteEnumFormalKind(_ declaration: EnumDeclSyntax) -> String? {
    let declaresEncoding = declaration.memberBlock.members.contains {
        $0.decl.as(VariableDeclSyntax.self)?.bindings.contains {
            $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "tlaValue"
        } == true
    }
    guard declaresEncoding else { return nil }
    let members = MemberBlockItemListSyntax([MemberBlockItemSyntax(decl: declaration)])
    guard let source = try? SourceDeclarationTypes.collectEnumVariables(from: members).first else { return nil }
    let kinds = Set(source.cases.map { item -> String? in
        switch item.value {
        case .constant: ".constant"
        case .string: ".string"
        case .int: ".integer"
        default: nil
        }
    })
    guard kinds.count == 1, let kind = kinds.first else { return nil }
    return kind
}

public protocol ValueEnumExpansion: MemberMacro {}
extension ValueEnumExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let enumDeclaration = declaration.as(EnumDeclSyntax.self),
              let firstCase = enumDeclaration.memberBlock.members.lazy.compactMap({
                  $0.decl.as(EnumCaseDeclSyntax.self)?.elements.first?.name.text
              }).first
        else {
            throw ModelMacroError.emptyValueEnum
        }
        return ["public static var defaultValue: Self { .\(raw: firstCase) }"]
    }
}
