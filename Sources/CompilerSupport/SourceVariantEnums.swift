import SwiftSyntax
import SwiftTLA

/// An authored enum whose cases carry payloads, such as `indirect enum Tree { case leaf; case node(Tree, Int, Tree) }`.
///
/// Its values are TLA+ records tagged with the case name (`CompiledVariantCase`). The enum may name itself in its
/// payloads: a recursive type, whose values are finite trees.
package struct SourceVariantEnum: Sendable {
    package struct Case: Sendable {
        package let name: String
        /// The label of each payload value when the case labels every value, nil when it labels none.
        package let labels: [String]?
        package let payload: [TypeSyntax]
        /// The case's tag: its `@TLAName` literal, or the case name.
        package let tag: String
    }

    package let typeName: String
    /// The record field that holds each case's tag: the enum's `@TLATag` literal, or `tag`.
    package let tagField: String
    package let cases: [Case]
    /// Why the declaration is not a model value, reported where a model uses the type.
    package let problem: String?
}

extension SourceDeclarationTypes {
    /// Member attributes are expanded in isolation. No step body or linked module
    /// is needed to tell a payload enum from a raw-value enum.
    package static func isPayloadEnum(_ declaration: EnumDeclSyntax) -> Bool {
        let inherited = inheritedTypeNames(in: declaration.inheritanceClause)
        guard !inherited.contains("Int"), !inherited.contains("String") else { return false }
        return declaration.memberBlock.members.contains { member in
            member.decl.as(EnumCaseDeclSyntax.self)?.elements.contains { $0.parameterClause != nil } == true
        }
    }

    /// Every enum member with a payload case and no raw type, except the actions: each is read when the model's
    /// types name it. A declaration that breaks a rule carries the rule as its `problem`.
    package static func collectVariantEnums(from members: MemberBlockItemListSyntax,
                                            excluding actionNamespace: String?) -> [String: SourceVariantEnum] {
        var variants: [String: SourceVariantEnum] = [:]
        for member in members {
            guard let declaration = member.decl.as(EnumDeclSyntax.self),
                  declaration.name.text != actionNamespace else { continue }
            guard isPayloadEnum(declaration) else { continue }
            let inherited = inheritedTypeNames(in: declaration.inheritanceClause)
            let name = declaration.name.sourceIdentifierName
            var cases: [SourceVariantEnum.Case] = []
            var problem: String?
            let tagAttributes = declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }
                .filter { attributeName($0) == "TLATag" }
            var tagField = CompiledVariantCase.defaultTagField
            if let attribute = tagAttributes.first {
                if tagAttributes.count == 1, let arguments = attribute.arguments?.as(LabeledExprListSyntax.self),
                   arguments.count == 1, arguments.first?.label == nil,
                   let field = arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                   !field.isEmpty {
                    tagField = field
                } else {
                    problem = "@TLATag names the tag field once, with one string literal"
                }
            }
            if declaration.genericParameterClause != nil {
                problem = "a generic enum with payloads requires resolved type arguments"
            } else if !inherited.contains("Hashable") {
                problem = "an enum with payloads in model state declares Hashable, so Swift derives its structural equality"
            }
            var tags: Set<String> = []
            let caseDeclarations = declaration.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
            for caseDeclaration in caseDeclarations {
              for element in caseDeclaration.elements {
                let tag = modelValueName(of: element, in: caseDeclaration)
                let parameters = Array(element.parameterClause?.parameters ?? [])
                let labels = parameters.map { $0.firstName?.sourceIdentifierName }
                let labelled = labels.compactMap { $0 }
                if parameters.contains(where: { $0.defaultValue != nil }) {
                    problem = problem ?? "case \(element.name.text) gives a payload value a default"
                } else if !labelled.isEmpty, labelled.count != labels.count {
                    problem = problem ?? "case \(element.name.text) labels some payload values and not others; label all or none"
                } else if labelled.contains(tagField) {
                    problem = problem ?? "case \(element.name.text) labels a payload value `\(tagField)`, the field that holds the case's tag"
                } else if !tags.insert(tag).inserted {
                    problem = problem ?? "two cases have the tag \"\(tag)\"; give each case its own @TLAName"
                }
                cases.append(.init(name: element.name.sourceIdentifierName,
                    labels: labelled.isEmpty ? nil : labelled, payload: parameters.map(\.type), tag: tag))
              }
            }
            variants[name] = SourceVariantEnum(typeName: name, tagField: tagField, cases: cases, problem: problem)
        }
        return variants
    }
}

extension SourceDeclarationTypes {
    /// The name of an attribute, `TLATag` for both `@TLATag` and `@SwiftTLAMacros.TLATag`.
    package static func attributeName(_ attribute: AttributeSyntax) -> String? {
        if let name = attribute.attributeName.as(IdentifierTypeSyntax.self) { return name.name.sourceIdentifierName }
        guard let name = attribute.attributeName.as(MemberTypeSyntax.self),
              let module = name.baseType.as(IdentifierTypeSyntax.self),
              module.name.sourceIdentifierName == "SwiftTLAMacros" else { return nil }
        return name.name.sourceIdentifierName
    }
}
