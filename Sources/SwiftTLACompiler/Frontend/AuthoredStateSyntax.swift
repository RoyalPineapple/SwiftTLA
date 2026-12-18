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
    package let configurationDomain: ExprSyntax?
    package enum DomainDependency {
        case keys(Int)
        case expression(input: Int, binder: String)
    }
    package let domainDependency: DomainDependency?
    /// Whether the domain is written `@In(values)`: any finite Swift collection of the field's type, read as a parameter's
    /// `@In` is. `@TLADomain(set)` is read as a formal set.
    package let domainIsCollection: Bool
    package let implicitDomain: ImplicitConfigurationDomain?
    package var hasExplicitDomain: Bool { configurationDomain != nil }
    package let identifier: TokenSyntax

    package indirect enum ImplicitConfigurationDomain {
        case integers, booleans, strings, swiftStrings, enumeration(String)
        /// Every value of the model's type parameter with this name.
        case keys(String)
        case subsets(Self, storage: String?), sequences(Self)
        /// A power set over a symbolic key domain, with the authored Swift storage type.
        case keySubsets(Self, storage: String)
        /// Every function from the first domain to the second: a dictionary input.
        case functions(Self, Self)

        package var swiftExpression: String {
            switch self {
            case .integers: "Int.all"
            case .booleans: "Bool.all"
            case .strings: "FormalString.all"
            case .swiftStrings: "String.all"
            case .enumeration(let name): name + ".all"
            case .keys(let name): name + ".all(named: " + String(reflecting: name) + ")"
            case .subsets(let member, let storage):
                "Subsets(of: " + member.swiftExpression + (storage.map { ".assuming(" + $0 + ".self)" } ?? "") + ")"
            case .keySubsets(let member, let storage):
                "SwiftTLA._configurationSubsets(of: " + member.swiftExpression + ", as: " + storage + ".self)"
            case .sequences(let member): "Sequences(of: " + member.swiftExpression + ")"
            case .functions(let key, let value): "Functions(from: " + key.swiftExpression + ", to: " + value.swiftExpression + ")"
            }
        }

        package func expression(using resolver: SourceTypeResolver, enumValues: (String) -> [TLAValue]?) -> StateExpr? {
            switch self {
            case .integers: return Int.all.stateExpr
            case .booleans: return Bool.all.stateExpr
            case .strings, .swiftStrings: return FormalString.all.stateExpr
            case .enumeration(let name): return enumValues(name).map { .value(.set(Set($0))) }
            case .keys(let name): return .typeParameterValues(name)
            case .subsets(let member, let storage):
                guard let domain = member.expression(using: resolver, enumValues: enumValues) else { return nil }
                guard let storage else { return .powerSet(domain) }
                guard let shape = try? resolver.formalShape(for: storage), shape.isSupported else { return nil }
                return .powerSet(.assertView(domain, shape))
            case .keySubsets(let member, _):
                return member.expression(using: resolver, enumValues: enumValues).map(StateExpr.powerSet)
            case .sequences(let member): return member.expression(using: resolver, enumValues: enumValues).map(StateExpr.sequenceSet)
            case .functions(let key, let value):
                guard let keys = key.expression(using: resolver, enumValues: enumValues),
                      let values = value.expression(using: resolver, enumValues: enumValues) else { return nil }
                return .functionSet(keys, values)
            }
        }
    }

    private static func defaultDomain(for type: CompiledValueType) -> ImplicitConfigurationDomain? {
        switch type {
        case .int: .integers
        case .bool: .booleans
        case .set(let element):
            defaultDomain(for: element).map { .subsets($0, storage: [.int, .bool].contains(element) ? nil : type.swiftType) }
        case .array(let element): defaultDomain(for: element).map(ImplicitConfigurationDomain.sequences)
        default: nil
        }
    }

    private static func configurationDomain(_ type: TypeSyntax, typeParameters: [String]) -> ImplicitConfigurationDomain? {
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            if identifier.genericArgumentClause == nil, identifier.name.text == "String" { return .swiftStrings }
            if identifier.name.text == "FormalString", identifier.genericArgumentClause == nil { return .strings }
            if identifier.genericArgumentClause == nil, typeParameters.contains(identifier.name.text) {
                return .keys(identifier.name.text)
            }
            if identifier.name.text == "Array", let element = identifier.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self),
               ModelTypeParameters.mentions(element, typeParameters),
               let domain = configurationDomain(element, typeParameters: typeParameters) {
                return .sequences(domain)
            }
            if ["Set", "FormalSet"].contains(identifier.name.text), let arguments = identifier.genericArgumentClause?.arguments,
               arguments.count == 1, let element = arguments.first?.argument.as(TypeSyntax.self),
               let domain = configurationDomain(element, typeParameters: typeParameters) {
                let inferred = identifier.name.text == "Set"
                    && (["Int", "Bool", "String", "FormalString"].contains(element.trimmedDescription)
                        || typeParameters.contains(element.trimmedDescription))
                if identifier.name.text == "Set", !inferred, ModelTypeParameters.mentions(element, typeParameters) {
                    return .keySubsets(domain, storage: type.trimmedDescription)
                }
                return .subsets(domain, storage: inferred ? nil : type.trimmedDescription)
            }
        }
        if let dictionary = type.as(DictionaryTypeSyntax.self), ModelTypeParameters.mentions(dictionary.key, typeParameters),
           let key = configurationDomain(dictionary.key, typeParameters: typeParameters),
           let value = configurationDomain(dictionary.value, typeParameters: typeParameters) {
            return .functions(key, value)
        }
        if let array = type.as(ArrayTypeSyntax.self), ModelTypeParameters.mentions(array.element, typeParameters),
           let domain = configurationDomain(array.element, typeParameters: typeParameters) {
            return .sequences(domain)
        }
        if let resolved = try? SourceTypeResolver().resolve(type) { return defaultDomain(for: resolved) }
        guard let nominal = type.as(IdentifierTypeSyntax.self), nominal.genericArgumentClause == nil else { return nil }
        return .enumeration(nominal.name.trimmedDescription)
    }

    /// `typeParameters` are the model's key type parameters; a configuration input of a key type takes
    /// every key as its implicit domain.
    package static func read(_ state: StructDeclSyntax, configuration: Bool = false, typeParameters: [String] = []) throws -> [Self] {
        try read(members: Array(state.memberBlock.members), ownerName: state.name.text, source: Syntax(state),
            configuration: configuration, typeParameters: typeParameters)
    }

    /// Reads stored fields from members of `ownerName`, in place, so each identifier keeps its source position.
    package static func read(
        members: [MemberBlockItemSyntax], ownerName: String, source: Syntax, configuration: Bool = false,
        typeParameters: [String] = [], allowsControl: Bool = false, initialType: String = "Self"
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
            var domainIsCollection = false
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
                case "TLADomain" where configuration && domain == nil:
                    if arguments.count == 1, argument.label == nil {
                        domain = argument.expression
                    } else if arguments.count == 2,
                              let path = argument.expression.as(KeyPathExprSyntax.self),
                              path.root?.trimmedDescription == ownerName || path.root?.trimmedDescription == "Self",
                              path.components.count == 1,
                              let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
                              let index = earlierFields[property.declName.baseName.sourceIdentifierName],
                              let last = arguments.last {
                        switch (argument.label?.text, last.label?.text) {
                        case ("keys", "values"):
                            dependency = .keys(index)
                            domain = last.expression
                        case ("from", nil):
                            guard let closure = last.expression.as(ClosureExprSyntax.self),
                                  ModelSpecificationSyntax.parameterNames(in: closure).count == 1,
                                  let binder = ModelSpecificationSyntax.parameterNames(in: closure).first,
                                  closure.statements.count == 1,
                                  let expression = closure.statements.first?.item.as(ExprSyntax.self) else {
                                throw SourceParseDiagnostic(message: "Give the domain one input and one expression.", source: last)
                            }
                            dependency = .expression(input: index, binder: binder)
                            domain = expression
                        default:
                            throw SourceParseDiagnostic(message: "Invalid dependent configuration domain.", source: attribute)
                        }
                    } else {
                        throw SourceParseDiagnostic(message: "Use a value domain or a key path to an earlier Configuration field and a value domain.", source: attribute)
                    }
                case "In" where configuration && domain == nil && arguments.count == 1 && argument.label == nil:
                    domainIsCollection = true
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
                    dependency = .expression(input: index, binder: name)
                    domain = ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(name)))
                case "In" where !configuration:
                    throw SourceParseDiagnostic(message: "`@In` gives the values of a configuration `let` or a parameter. "
                        + "A state `var` starts at its value, or at each of `anyOf(values)`.", source: attribute)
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
            var implicitDomain: ImplicitConfigurationDomain?
            if configuration {
                guard initial == nil, let annotation = binding.typeAnnotation else {
                    throw SourceParseDiagnostic(message: "Declare a Configuration input with an explicit type and no initial value.", source: binding)
                }
                if domain == nil {
                    implicitDomain = configurationDomain(annotation.type, typeParameters: typeParameters)
                    guard implicitDomain != nil else {
                        throw SourceParseDiagnostic(message: "Supply @TLADomain when the field type has no implicit configuration domain.", source: binding)
                    }
                }
            }
            earlierFields[identifier.sourceIdentifierName] = earlierFields.count
            return Self(name: identifier.sourceIdentifierName, tlaName: tlaName, displayLabel: displayLabel,
                        isControl: isControl, usesRefinementLabels: usesRefinementLabels, fieldType: type, initial: initial,
                        preferredInitial: preferred.flatMap { $0[identifier.identifier?.name ?? identifier.text] ?? initial },
                        configurationDomain: domain, domainDependency: dependency, domainIsCollection: domainIsCollection,
                        implicitDomain: implicitDomain, identifier: identifier)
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
