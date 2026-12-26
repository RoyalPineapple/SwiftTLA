import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA
import enum SwiftTLACheckedModel.ModelType

/// The shared-state declarations read by the attached State macro and the source compiler.
package struct AuthoredStateField {
    package let name: String
    package let tlaName: String?
    package let displayLabel: String?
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
        guard case .inferred(let value) = fieldType else { return type }
        return value.inferredSpelling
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
        initialType: String = "Self", model: StructModelSyntax? = nil
    ) throws -> [Self] {
        var earlierFields: [String: Int] = [:]
        var preferred: Set<String>?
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
            var arguments: Set<String> = []
            for argument in call.arguments {
                guard let name = argument.label?.identifier?.name, arguments.insert(name).inserted else {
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
            var domain: ExprSyntax?
            var dependency: DomainDependency?
            for entry in variable.attributes {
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
            } else if let checked = model?.checkedModel?.fields.first(where: { $0.name.swift == identifier.text }),
                      let inferred = CompiledValueType.checkedStorage(checked.type) {
                type = .inferred(inferred)
            } else if let initial, SourceIntegerLiteral.value(initial) != nil {
                type = .inferred(.int)
            } else if initial?.is(BooleanLiteralExprSyntax.self) == true {
                type = .inferred(.bool)
            } else if let initial, let named = Self.namedType(of: initial) {
                // `var graph = StateGraph(count: 0, ...)`, `var verdict = Verdict.holds`: the type the value names.
                type = .annotated(TypeSyntax(IdentifierTypeSyntax(name: named)))
            } else if let call = initial?.as(FunctionCallExprSyntax.self), call.arguments.isEmpty {
                // `var phone = Phone()` holds another model: a member, which only the wiring can hold.
                throw SourceParseDiagnostic(message: "Give the field a type or an initializer with an inferred type. "
                    + "If '\(identifier.sourceIdentifierName)' holds another model, it is a member: "
                    + "mark it @Owned or @Linked.", source: binding)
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
                        fieldType: type, initial: initial,
                        configurationDomain: domain, domainDependency: dependency, identifier: identifier)
        }
        if let preferred, !preferred.isSubset(of: Set(fields.map(\.name)))
            || fields.contains(where: { $0.initial == nil && !preferred.contains($0.name) }) {
            throw SourceParseDiagnostic(message: "Initialize every required State field and use only its stored field names.", source: source)
        }
        return fields
    }
}

extension CompiledValueType {
    var inferredSpelling: String {
        switch self {
        case .int: nativeIntType
        case .bool: nativeBoolType
        case .string: nativeStringType
        case .array(let element): "[\(element.inferredSpelling)]"
        case .dictionary(let key, let value): "[\(key.inferredSpelling): \(value.inferredSpelling)]"
        default: swiftType
        }
    }

    /// Preserve the source collection shape for an unannotated literal. The gate
    /// already checked every element, including the keys of a dictionary.
    static func checkedStorage(_ type: ModelType) -> CompiledValueType? {
        switch type {
        case .int: return .int
        case .bool: return .bool
        case .string: return .string
        // The declaration-only model can name a service's result type by
        // its emitted Swift alias. The module gate resolves its actual shape.
        case .key(let name): return .parameter(name)
        case .set(let item): return checkedStorage(item).map(Self.set)
        case .array(let item): return checkedStorage(item).map(Self.array)
        case .dictionary(let key, let value):
            guard let index = checkedStorage(key), let item = checkedStorage(value) else { return nil }
            return .dictionary(index, item)
        default: return nil
        }
    }
}

package struct SpecTypeHeader {
    package let state: String?
    package let actions: String?
    package let configuration: String?
    package let effects: String?
    /// The protocols of the model's `@Service` properties: what it needs from outside.
    package var serviceNeeds: [String] = []
    /// Whether the services answer every request inside the step that asks it (`Gate.answersEveryRequestInPlace`).
    package var servicesAnswerInPlace = false
    /// Whether a process of the model awaits a service's reply: its steps then run on a machine, which waits for it.
    package var awaitsServices: Bool { !serviceNeeds.isEmpty && !servicesAnswerInPlace }
}

extension AuthoredStateField {
    /// The type a field's initial value names: `StateGraph(count: 0, ...)`, `Verdict.holds` or
    /// `Verdict.broken(trace: t)`. A call without arguments may hold a model, so it names none here.
    static func namedType(of value: ExprSyntax) -> TokenSyntax? {
        var expression = value
        if let call = expression.as(FunctionCallExprSyntax.self) {
            if call.calledExpression.is(DeclReferenceExprSyntax.self), call.arguments.isEmpty { return nil }
            expression = call.calledExpression
        }
        if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base { expression = base }
        guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
              reference.baseName.text != "Self", reference.baseName.text.first?.isUppercase == true else { return nil }
        return reference.baseName.trimmed
    }
}
