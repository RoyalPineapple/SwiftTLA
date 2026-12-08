import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLANativeCompiler

import SwiftTLAModelExpansion

public struct ModelMacro: ModelExpansion {
    public static let formalModules: [String: TLASpec] = [:]
}

public struct FiniteEnumMacro: MemberMacro, ExtensionMacro {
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
        var members: [DeclSyntax] = []
        if SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause).contains("FormalCollectionElement") {
            let branches = cases.enumerated().map { "case .\($0.element): return \($0.offset)" }.joined(separator: "\n")
            members += [
                "private var _formalSetIndex: Swift.Int { switch self { \(raw: branches) } }",
                "public static func equal(_ lhs: Self, _ rhs: Self) -> Swift.Bool { lhs._formalSetIndex == rhs._formalSetIndex }",
                "public static func hash(_ value: Self, into hasher: inout Swift.Hasher) { hasher.combine(value._formalSetIndex) }"
            ]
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
        return [try ExtensionDeclSyntax("extension \(type): SwiftTLA.FiniteTLAValueDomain {}")]
    }
}

public struct ValueEnumMacro: MemberMacro {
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
