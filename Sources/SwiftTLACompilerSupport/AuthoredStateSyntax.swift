import SwiftSyntax
import SwiftParser
import SwiftTLA

/// The shared-state declarations read by the attached State macro and the source compiler.
package struct AuthoredStateField {
    package let name: String
    package let tlaName: String?
    package let type: String
    package let initial: ExprSyntax?
    package let configurationDomain: ExprSyntax?
    package let identifier: TokenSyntax

    private static func domainSource(for type: CompiledValueType) -> String? {
        switch type {
        case .int: "Int.all"
        case .bool: "Bool.all"
        case .set(.int): "Subsets(of: Int.all)"
        case .set(.bool): "Subsets(of: Bool.all)"
        case .set(let element):
            domainSource(for: element).map { "Subsets(of: " + $0 + ".assuming(" + type.swiftType + ".self))" }
        case .array(let element): domainSource(for: element).map { "Sequences(of: " + $0 + ")" }
        default: nil
        }
    }

    private static func configurationDomainSource(_ type: TypeSyntax) -> String? {
        if let generic = type.as(IdentifierTypeSyntax.self), generic.name.text == "FormalSet",
           let arguments = generic.genericArgumentClause?.arguments, arguments.count == 1,
           let element = arguments.first?.argument.as(IdentifierTypeSyntax.self), element.genericArgumentClause == nil {
            return "Subsets(of: \(element.trimmedDescription).all.assuming(\(type.trimmedDescription).self))"
        }
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            if identifier.name.text == "FormalString", identifier.genericArgumentClause == nil { return "FormalString.all" }
            if identifier.name.text == "Set", let arguments = identifier.genericArgumentClause?.arguments,
               arguments.count == 1, let element = arguments.first?.argument.as(TypeSyntax.self),
               let domain = configurationDomainSource(element) {
                switch element.trimmedDescription {
                case "Int", "Bool", "FormalString": return "Subsets(of: " + domain + ")"
                default: return "Subsets(of: " + domain + ".assuming(" + type.trimmedDescription + ".self))"
                }
            }
        }
        if let resolved = try? SourceTypeResolver().resolve(type) {
            return domainSource(for: resolved)
        }
        // The attached macro sees only the field spelling. The source compiler checks its finite enum declaration.
        guard let nominal = type.as(IdentifierTypeSyntax.self), nominal.genericArgumentClause == nil else { return nil }
        return nominal.name.trimmedDescription + ".all"
    }

    package static func read(_ state: StructDeclSyntax, configuration: Bool = false) throws -> [Self] {
        try state.memberBlock.members.map { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.modifiers.allSatisfy({ ["public", "package", "internal"].contains($0.name.text) }),
                  variable.bindingSpecifier.text == (configuration ? "let" : "var"), variable.bindings.count == 1,
                  let binding = variable.bindings.first, binding.accessorBlock == nil,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else {
                throw SourceParseDiagnostic(message: configuration ? "Declare each Configuration input as a stored let." : "Declare each persistent State field as a stored var.", source: member.trimmedDescription)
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
            guard let type else {
                throw SourceParseDiagnostic(message: "Give the field a type or an initializer with an inferred type.", source: binding.trimmedDescription)
            }
            var domain: ExprSyntax?
            if configuration {
                guard initial == nil, let annotation = binding.typeAnnotation,
                      let spelling = configurationDomainSource(annotation.type) else {
                    throw SourceParseDiagnostic(message: "Declare a Configuration input with a supported value domain: Int, Bool, sets of either, arrays, finite model values, or a FormalSet of finite model values.", source: binding.trimmedDescription)
                }
                var parser = Parser(spelling)
                domain = ExprSyntax.parse(from: &parser)
            }
            return Self(name: identifier.text, tlaName: tlaName, type: type, initial: initial,
                        configurationDomain: domain, identifier: identifier)
        }
    }
}

package struct SpecTypeHeader {
    package let state: String?
    package let actions: String?
    package let configuration: String?
    package let effects: String?
    package let name: String?
    package let domains: ExprSyntax?

    /// Finds the typed field registration at its authored position after parameter declarations.
    package func scopedFields(in closure: ClosureExprSyntax) throws -> (receiver: String, arguments: LabeledExprListSyntax)? {
        var result: (String, LabeledExprListSyntax)?
        for item in closure.statements {
            guard let variable = item.item.as(VariableDeclSyntax.self), let binding = variable.bindings.first,
                  let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == state,
                  member.declName.baseName.text == "initially" else { continue }
            guard result == nil, domains == nil, variable.bindingSpecifier.text == "let",
                  variable.bindings.count == 1, let receiver = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let first = call.arguments.first, first.label?.text == "in",
                  first.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == ModelSpecificationSyntax.parameterNames(in: closure).first
            else { throw SourceParseDiagnostic(message: "Bind the initial state once in the enclosing specification scope.", source: variable.trimmedDescription) }
            result = (receiver, LabeledExprListSyntax(call.arguments.dropFirst()))
        }
        return result
    }

    package func hasScope(parameterCount: Int) -> Bool {
        parameterCount == (effects == nil ? 2 : 3)
    }

    package static func read(_ arguments: LabeledExprListSyntax) throws -> Self? {
        func metatype(_ expr: ExprSyntax?) -> String? {
            guard let member = expr?.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "self"
            else { return nil }
            return member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        }
        guard let first = arguments.first else { return nil }
        if first.label?.text == "configuration" {
            guard metatype(first.expression) == "Configuration",
                  arguments.count == 1 || (arguments.count == 2 && arguments.last?.label?.text == "named" &&
                      arguments.last?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil) else {
                throw SourceParseDiagnostic(message: "Register Configuration.self and an optional literal name for an assumption.", source: first.trimmedDescription)
            }
            return Self(state: nil, actions: nil, configuration: "Configuration", effects: nil,
                        name: arguments.last?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, domains: nil)
        }
        guard first.label == nil, let state = metatype(first.expression) else { return nil }
        var values: [String: ExprSyntax] = [:]
        for arg in arguments.dropFirst() {
            guard let label = arg.label?.text, ["actions", "configuration", "effects", "named", "initially"].contains(label),
                  values.updateValue(arg.expression, forKey: label) == nil else {
                throw SourceParseDiagnostic(message: "Supply each #spec header argument once.", source: arg.trimmedDescription)
            }
        }
        let name = values["named"]?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        let actions = metatype(values["actions"])
        let configuration = metatype(values["configuration"])
        let effects = metatype(values["effects"])
        guard (values["named"] == nil || name != nil), (values["actions"] == nil || actions != nil),
              (values["configuration"] == nil || configuration == "Configuration"), (values["effects"] == nil || effects != nil) else {
            throw SourceParseDiagnostic(message: "Use a literal module name and explicit declaration metatypes.", source: first.trimmedDescription)
        }
        return Self(state: state, actions: actions, configuration: configuration, effects: effects, name: name, domains: values["initially"])
    }
}
