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
    }

    package let typeName: String
    package let cases: [Case]
    /// Why the declaration is not a model value, reported where a model uses the type.
    package let problem: String?
}

extension SourceDeclarationTypes {
    /// Every enum member with a payload case and no raw type, except the actions: each is read when the model's
    /// types name it. A declaration that breaks a rule carries the rule as its `problem`.
    package static func collectVariantEnums(from members: MemberBlockItemListSyntax,
                                            excluding actionNamespace: String?) -> [String: SourceVariantEnum] {
        var variants: [String: SourceVariantEnum] = [:]
        for member in members {
            guard let declaration = member.decl.as(EnumDeclSyntax.self),
                  declaration.name.text != actionNamespace else { continue }
            let elements = declaration.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
                .flatMap(\.elements)
            guard elements.contains(where: { $0.parameterClause != nil }) else { continue }
            let inherited = inheritedTypeNames(in: declaration.inheritanceClause)
            guard !inherited.contains("Int"), !inherited.contains("String") else { continue }
            let name = declaration.name.sourceIdentifierName
            var cases: [SourceVariantEnum.Case] = []
            var problem: String?
            if declaration.genericParameterClause != nil {
                problem = "a generic enum with payloads requires resolved type arguments"
            } else if !inherited.contains("Hashable") {
                problem = "an enum with payloads in model state declares Hashable, so Swift derives its structural equality"
            }
            for element in elements {
                let parameters = Array(element.parameterClause?.parameters ?? [])
                let labels = parameters.map { $0.firstName?.sourceIdentifierName }
                let labelled = labels.compactMap { $0 }
                if parameters.contains(where: { $0.defaultValue != nil }) {
                    problem = problem ?? "case \(element.name.text) gives a payload value a default"
                } else if !labelled.isEmpty, labelled.count != labels.count {
                    problem = problem ?? "case \(element.name.text) labels some payload values and not others; label all or none"
                } else if labelled.contains(CompiledVariantCase.tagField) {
                    problem = problem ?? "case \(element.name.text) labels a payload value `tag`, the field that holds the case name"
                }
                cases.append(.init(name: element.name.sourceIdentifierName,
                    labels: labelled.isEmpty ? nil : labelled, payload: parameters.map(\.type)))
            }
            variants[name] = SourceVariantEnum(typeName: name, cases: cases, problem: problem)
        }
        return variants
    }
}
