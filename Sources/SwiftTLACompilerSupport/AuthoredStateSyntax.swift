import SwiftSyntax
import SwiftParser
import SwiftTLA

/// The shared-state declarations read by the attached State macro and the source compiler.
package struct AuthoredStateField {
    package let name: String
    package let tlaName: String?
    package let type: String
    package let initial: ExprSyntax?

    package static func read(_ state: StructDeclSyntax) throws -> [Self] {
        try state.memberBlock.members.map { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.modifiers.allSatisfy({ ["public", "package", "internal"].contains($0.name.text) }),
                  variable.bindingSpecifier.text == "var", variable.bindings.count == 1,
                  let binding = variable.bindings.first, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                throw SourceParseDiagnostic(message: "Declare each persistent State field as a stored var.", source: member.trimmedDescription)
            }
            let tlaName: String?
            if variable.attributes.isEmpty {
                tlaName = nil
            } else if variable.attributes.count == 1,
                      let attribute = variable.attributes.first?.as(AttributeSyntax.self),
                      attribute.attributeName.trimmedDescription == "TLAName",
                      let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
                      let spelling = arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                tlaName = spelling
            } else {
                throw SourceParseDiagnostic(message: "Use @TLAName with one literal formal name on a stored State field.", source: variable.trimmedDescription)
            }
            let initial = binding.initializer?.value
            let type = binding.typeAnnotation?.type.trimmedDescription
                ?? initial.flatMap { value in
                    SourceIntegerLiteral.value(value) != nil ? "Int" :
                        (value.is(BooleanLiteralExprSyntax.self) ? "Bool" : nil)
                }
            guard let type, initial != nil || type == "Int" else {
                throw SourceParseDiagnostic(message: "Supply a field type and initializer, or an Int field with an initial range.", source: binding.trimmedDescription)
            }
            return Self(name: name, tlaName: tlaName, type: type, initial: initial)
        }
    }
}

package struct SpecTypeHeader {
    package let state: String
    package let actions: String?
    package let effects: String?
    package let name: String?
    package let domains: ExprSyntax?

    package func hasScope(parameterCount: Int) -> Bool {
        parameterCount == (effects == nil ? 2 : 3)
    }

    package static func read(_ arguments: LabeledExprListSyntax) throws -> Self? {
        func metatype(_ expr: ExprSyntax?) -> String? {
            guard let member = expr?.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "self"
            else { return nil }
            return member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        }
        guard let first = arguments.first, first.label == nil, let state = metatype(first.expression) else { return nil }
        var values: [String: ExprSyntax] = [:]
        for arg in arguments.dropFirst() {
            guard let label = arg.label?.text, ["actions", "effects", "named", "initially"].contains(label),
                  values.updateValue(arg.expression, forKey: label) == nil else {
                throw SourceParseDiagnostic(message: "Supply each #spec header argument once.", source: arg.trimmedDescription)
            }
        }
        let name = values["named"]?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        let actions = metatype(values["actions"])
        let effects = metatype(values["effects"])
        guard (values["named"] == nil || name != nil), (values["actions"] == nil || actions != nil),
              (values["effects"] == nil || effects != nil) else {
            throw SourceParseDiagnostic(message: "Use a literal module name and explicit declaration metatypes.", source: first.trimmedDescription)
        }
        return Self(state: state, actions: actions, effects: effects, name: name, domains: values["initially"])
    }
}
