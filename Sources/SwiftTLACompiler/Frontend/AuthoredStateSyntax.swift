import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

/// The shared-state declarations read by the attached State macro and the source compiler.
package struct AuthoredStateField {
    package let name: String
    package let tlaName: String?
    package let displayLabel: String?
    package let isControl: Bool
    package let usesRefinementLabels: Bool
    private enum FieldType {
        case annotated(TypeSyntax), inferred(CompiledValueType)
    }
    private let fieldType: FieldType
    package var annotatedType: TypeSyntax? {
        guard case .annotated(let type) = fieldType else { return nil }
        return type
    }

    package var type: String {
        switch fieldType {
        case .annotated(let type): type.trimmedDescription
        case .inferred(let type): type.swiftType
        }
    }

    /// Generated Swift names inferred primitives explicitly so user declarations cannot shadow them.
    package var emittedType: String {
        switch fieldType {
        case .inferred(.int): nativeIntTypeTokens.joined()
        case .inferred(.bool): nativeBoolTypeTokens.joined()
        default: type
        }
    }

    package func resolvedType(using resolver: SourceTypeResolver) throws -> CompiledValueType {
        switch fieldType {
        case .annotated(let type): try resolver.resolve(type)
        case .inferred(let type): type
        }
    }
    package func authoredSwiftType(using resolver: SourceTypeResolver) throws -> AuthoredSwiftType? {
        guard case .annotated(let type) = fieldType else { return nil }
        return try resolver.authoredSwiftType(for: type)
    }

    package let initial: ExprSyntax?
    package let preferredInitial: ExprSyntax?
    package var fixedInitial: ExprSyntax? { preferredInitial ?? initial }
    /// The values a configuration field may be given, written `@In(values)` on it: any finite Swift collection of the
    /// field's type, read as a parameter's `@In` is. A field without `@In` has no domain: its value is always given.
    package let configurationDomain: ExprSyntax?
    /// `@In(\Self.nodes)`: the domain is the value of an earlier configuration field, bound to `binder`.
    package struct DomainDependency {
        package let input: Int
        package let binder: String
    }
    package let domainDependency: DomainDependency?
    package var hasExplicitDomain: Bool { configurationDomain != nil }
    package let identifier: TokenSyntax

    package static func read(_ state: StructDeclSyntax, configuration: Bool = false) throws -> [Self] {
        try read(members: Array(state.memberBlock.members), ownerName: state.name.text, source: Syntax(state),
            configuration: configuration)
    }

    /// Reads stored fields from members of `ownerName`, in place, so each identifier keeps its source position.
    package static func read(
        members: [MemberBlockItemSyntax], ownerName: String, source: Syntax, configuration: Bool = false,
        allowsControl: Bool = false, initialType: String = "Self"
    ) throws -> [Self] {
        var earlierFields: [String: Int] = [:]
        var preferred: [String: ExprSyntax]?
        var stored: [MemberBlockItemSyntax] = []
        for member in members {
            guard !configuration, let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.modifiers.contains(where: { $0.name.text == "static" }) else {
                stored.append(member)
                continue
            }
            guard preferred == nil, variable.bindingSpecifier.text == "var", variable.bindings.count == 1,
                  let binding = variable.bindings.first, binding.pattern.trimmedDescription == "initial",
                  binding.typeAnnotation?.type.trimmedDescription == initialType,
                  let call = ModelSpecificationSyntax.singleGetterExpression(binding)?.as(FunctionCallExprSyntax.self),
                  call.calledExpression.trimmedDescription == initialType || call.calledExpression.trimmedDescription == ".init",
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
                throw SourceParseDiagnostic(
                    message: "Declare static var initial: \(initialType) with a single memberwise initializer.", source: member)
            }
            var arguments: [String: ExprSyntax] = [:]
            for argument in call.arguments {
                guard let name = argument.label?.identifier?.name, arguments.updateValue(argument.expression, forKey: name) == nil else {
                    throw SourceParseDiagnostic(message: "Name each initial State field once.", source: argument)
                }
            }
            preferred = arguments
        }
        let fields = try stored.map { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.modifiers.allSatisfy({ ["public", "package", "internal", "private", "fileprivate"].contains($0.name.text) }),
                  variable.bindingSpecifier.text == (configuration ? "let" : "var"), variable.bindings.count == 1,
                  let binding = variable.bindings.first, binding.accessorBlock == nil,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else {
                throw SourceParseDiagnostic(message: configuration ? "Declare each Configuration input as a stored let." : "Declare each persistent State field as a stored var.", source: member)
            }
            var tlaName: String?
            var displayLabel: String?
            var isControl = false
            var usesRefinementLabels = false
            var domain: ExprSyntax?
            var dependency: DomainDependency?
            for entry in variable.attributes {
                if let attribute = entry.as(AttributeSyntax.self), SourceDeclarationTypes.attributeName(attribute) == "Control" {
                    guard allowsControl, !configuration, !isControl else {
                        throw SourceParseDiagnostic(message: "Use one @Control on a stored var of a @TLAModel struct.", source: attribute)
                    }
                    if let options = attribute.arguments, options.as(LabeledExprListSyntax.self)?.isEmpty != true {
                        guard let labels = options.as(LabeledExprListSyntax.self), labels.count == 1,
                              let label = labels.first, label.label?.text == "refinementLabels",
                              let choice = label.expression.as(BooleanLiteralExprSyntax.self) else {
                            throw SourceParseDiagnostic(message: "Use a literal Boolean for @Control(refinementLabels:).", source: attribute)
                        }
                        usesRefinementLabels = choice.literal.text == "true"
                    }
                    isControl = true
                    continue
                }
                guard let attribute = entry.as(AttributeSyntax.self),
                      let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), let argument = arguments.first else {
                    throw SourceParseDiagnostic(message: "Expected a model field attribute with arguments.", source: entry)
                }
                switch attribute.attributeName.trimmedDescription {
                case "TLAName" where tlaName == nil && arguments.count == 1 && argument.label == nil:
                    guard let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                        throw SourceParseDiagnostic(message: "Use a literal formal name with @TLAName.", source: attribute)
                    }
                    tlaName = name
                case "TLAName" where displayLabel == nil && arguments.count == 1 && argument.label?.text == "label":
                    guard let label = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                          !label.isEmpty else {
                        throw SourceParseDiagnostic(message: "Use a nonempty literal display label.", source: attribute)
                    }
                    displayLabel = label
                case "In" where configuration && domain == nil && arguments.count == 1 && argument.label == nil:
                    guard let path = argument.expression.as(KeyPathExprSyntax.self) else {
                        domain = argument.expression
                        break
                    }
                    // `@In(\Self.nodes)`: the members of an earlier configuration field, read by its name.
                    guard path.root?.trimmedDescription == ownerName || path.root?.trimmedDescription == "Self",
                          path.components.count == 1,
                          let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
                          let index = earlierFields[property.declName.baseName.sourceIdentifierName] else {
                        throw SourceParseDiagnostic(message: "A key path in `@In` on a configuration field names an earlier "
                            + "configuration field: `@In(\\Self.nodes)`.", source: attribute)
                    }
                    let name = property.declName.baseName.sourceIdentifierName
                    dependency = DomainDependency(input: index, binder: name)
                    domain = ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(name)))
                case "In" where !configuration:
                    throw SourceParseDiagnostic(message: "`@In` gives the values of a configuration `let` or a parameter. "
                        + "A state `var` starts at its value, or at each of `#anyOf(values)`.", source: attribute)
                default:
                    throw SourceParseDiagnostic(message: "Unsupported or repeated model field attribute.", source: attribute)
                }
            }
            let initial = binding.initializer?.value
            let type: FieldType
            if let annotation = binding.typeAnnotation {
                type = .annotated(annotation.type)
            } else if let initial, SourceIntegerLiteral.value(initial) != nil {
                type = .inferred(.int)
            } else if initial?.is(BooleanLiteralExprSyntax.self) == true {
                type = .inferred(.bool)
            } else if let call = initial?.as(FunctionCallExprSyntax.self), call.arguments.isEmpty {
                // `var phone = Phone()` holds another model: a member, which only the wiring can hold.
                throw SourceParseDiagnostic(message: "Give the field a type or an initializer with an inferred type. "
                    + "If '\(identifier.sourceIdentifierName)' holds another model, it is a member: "
                    + "name it in the model's @Wiring.", source: binding)
            } else {
                throw SourceParseDiagnostic(message: "Give the field a type or an initializer with an inferred type.", source: binding)
            }
            if configuration {
                guard initial == nil, binding.typeAnnotation != nil else {
                    throw SourceParseDiagnostic(message: "Declare a Configuration input with an explicit type and no initial value.", source: binding)
                }
            }
            earlierFields[identifier.sourceIdentifierName] = earlierFields.count
            return Self(name: identifier.sourceIdentifierName, tlaName: tlaName, displayLabel: displayLabel,
                        isControl: isControl, usesRefinementLabels: usesRefinementLabels, fieldType: type, initial: initial,
                        preferredInitial: preferred.flatMap { $0[identifier.identifier?.name ?? identifier.text] ?? initial },
                        configurationDomain: domain, domainDependency: dependency, identifier: identifier)
        }
        if let preferred, !Set(preferred.keys).isSubset(of: Set(fields.map(\.name))) || fields.contains(where: { $0.preferredInitial == nil }) {
            throw SourceParseDiagnostic(message: "Initialize every required State field and use only its stored field names.", source: source)
        }
        return fields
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
            else { throw SourceParseDiagnostic(message: "Bind the initial state once in the enclosing specification scope.", source: variable) }
            result = (receiver, LabeledExprListSyntax(call.arguments.dropFirst()))
        }
        return result
    }

    package func stateReceiver(in closure: ClosureExprSyntax) throws -> String? {
        guard state != nil else { return nil }
        return try scopedFields(in: closure)?.receiver ?? ModelSpecificationSyntax.parameterNames(in: closure).first
    }

    package func hasScope(parameterCount: Int) -> Bool {
        parameterCount == (effects == nil ? 2 : 3)
    }

    static func metatype(_ expr: ExprSyntax?) -> String? {
        guard let member = expr?.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "self"
        else { return nil }
        return member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
    }

    package static func read(_ arguments: LabeledExprListSyntax) throws -> Self? {
        guard let first = arguments.first else { return nil }
        if first.label?.text == "configuration" {
            guard metatype(first.expression) == "Configuration",
                  arguments.count == 1 || (arguments.count == 2 && arguments.last?.label?.text == "named" &&
                      arguments.last?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil) else {
                throw SourceParseDiagnostic(message: "Register Configuration.self and an optional literal name for an assumption.", source: first)
            }
            return Self(state: nil, actions: nil, configuration: "Configuration", effects: nil,
                        name: arguments.last?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, domains: nil)
        }
        guard first.label == nil, let state = metatype(first.expression) else { return nil }
        var values: [String: ExprSyntax] = [:]
        for arg in arguments.dropFirst() {
            guard let label = arg.label?.text, ["actions", "configuration", "effects", "named", "initially"].contains(label),
                  values.updateValue(arg.expression, forKey: label) == nil else {
                throw SourceParseDiagnostic(message: "Supply each #spec header argument once.", source: arg)
            }
        }
        let name = values["named"]?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        let actions = metatype(values["actions"])
        let configuration = metatype(values["configuration"])
        let effects = metatype(values["effects"])
        guard (values["named"] == nil || name != nil), (values["actions"] == nil || actions != nil),
              (values["configuration"] == nil || configuration == "Configuration"), (values["effects"] == nil || effects != nil) else {
            throw SourceParseDiagnostic(message: "Use a literal module name and explicit declaration metatypes.", source: first)
        }
        return Self(state: state, actions: actions, configuration: configuration, effects: effects, name: name, domains: values["initially"])
    }
}
