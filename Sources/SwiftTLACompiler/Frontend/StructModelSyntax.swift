import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// A model written as one Swift struct: `let` properties are the configuration, `static let`s are constants, stored `var`s are the state, `@Action` mutating methods are the actions and `@Invariant` Boolean
/// properties are the invariants. Everything is read in place, so diagnostics point at the author's source.
package struct StructModelSyntax {
    package struct Parameter {
        /// The action case's payload label: the argument label, or the local name when the label is `_`.
        let label: String
        let name: String
        let type: TypeSyntax
        /// The domain written on the parameter as `@In(domain)`, when there is one.
        let domain: ExprSyntax?
        let syntax: FunctionParameterSyntax
    }

    package struct ActionMethod {
        let function: FunctionDeclSyntax
        let formalName: String
        let swiftName: String
        let parameters: [Parameter]
        var body: CodeBlockItemListSyntax { function.body?.statements ?? [] }
    }

    package struct InvariantProperty {
        let declaration: VariableDeclSyntax
        let name: String
        let body: CodeBlockItemListSyntax
    }

    package let model: StructDeclSyntax
    let stateFields: [MemberBlockItemSyntax]
    let configurationFields: [MemberBlockItemSyntax]
    let constants: [VariableDeclSyntax]
    /// Computed instance properties: values derived from the configuration, constants or state, read by name.
    let derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)]
    let actions: [ActionMethod]
    let invariants: [InvariantProperty]

    package var typeName: String { model.name.text }

    /// Every part of the model the parser reads, for finding the helper functions it calls.
    var definitionNodes: [Syntax] {
        stateFields.map { Syntax($0) } + constants.map { Syntax($0) } + derived.map { Syntax($0.body) }
            + actions.map { Syntax($0.function) }
            + invariants.map { Syntax($0.declaration) }
    }
    package static let stateTypeName = "State"
    package static let configurationTypeName = "Configuration"
    package static let actionTypeName = "Action"

    package var header: SpecTypeHeader {
        SpecTypeHeader(state: Self.stateTypeName, actions: Self.actionTypeName,
            configuration: configurationFields.isEmpty ? nil : Self.configurationTypeName, effects: nil, name: nil, domains: nil)
    }

    /// A struct with at least one `@Action` method is a struct model.
    package static func read(_ declaration: some DeclGroupSyntax) throws -> Self? {
        guard let model = declaration.as(StructDeclSyntax.self) else { return nil }
        let members = model.memberBlock.members
        guard members.contains(where: { $0.decl.as(FunctionDeclSyntax.self).map(actionAttribute) != nil }) else { return nil }
        var state: [MemberBlockItemSyntax] = []
        var configuration: [MemberBlockItemSyntax] = []
        var constants: [VariableDeclSyntax] = []
        var derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)] = []
        var actions: [ActionMethod] = []
        var invariants: [InvariantProperty] = []
        for member in members {
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                guard let attribute = actionAttribute(function) else { continue }
                actions.append(try actionMethod(function, attribute: attribute))
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            // A `static let` with a value is a constant; it can also name a parameter's domain, `@In(ballots)`.
            if variable.modifiers.contains(where: { $0.name.text == "static" }) {
                if variable.bindingSpecifier.text == "let", variable.bindings.count == 1,
                   variable.bindings.first?.initializer != nil {
                    constants.append(variable)
                }
                continue
            }
            if let attribute = attribute(named: "Invariant", in: variable.attributes) {
                invariants.append(try invariantProperty(variable, attribute: attribute))
                continue
            }
            guard variable.bindings.count == 1, let binding = variable.bindings.first else {
                throw SourceParseDiagnostic(message: "Declare one model property per line.", source: variable)
            }
            if let accessors = binding.accessorBlock, !accessors.isObserverOnly {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let body = accessors.getterBody else {
                    throw SourceParseDiagnostic(message: "A derived model property has only a getter.", source: binding)
                }
                derived.append((name, body))
                continue
            }
            if binding.accessorBlock != nil {
                throw SourceParseDiagnostic(message: "A model property has no observers.", source: binding)
            }
            if variable.bindingSpecifier.text == "var" {
                state.append(member)
            } else if binding.initializer == nil {
                configuration.append(member)
            } else {
                throw SourceParseDiagnostic(message: "A model constant is a `static let`; an instance `let` is a configuration "
                    + "input, given when the model is checked.", source: variable)
            }
        }
        for initializer in members.compactMap({ $0.decl.as(InitializerDeclSyntax.self) }) {
            throw SourceParseDiagnostic(message: "Give each state property its initial value where it is declared.", source: initializer)
        }
        return Self(model: model, stateFields: state, configurationFields: configuration, constants: constants,
            derived: derived, actions: actions, invariants: invariants)
    }

    /// The nested `State`, `Configuration` and `Action` declarations the generated machine runs on: the model's own
    /// properties, verbatim, and one action case per `@Action` method.
    package func generatedDeclarations() -> [DeclSyntax] {
        let access = model.modifiers.first { ["public", "package"].contains($0.name.text) }.map { $0.name.text + " " } ?? ""
        func members(_ list: [MemberBlockItemSyntax]) -> String {
            list.map { "    " + $0.decl.trimmedDescription }.joined(separator: "\n")
        }
        var source = "\(access)struct \(Self.stateTypeName) {\n\(members(stateFields))\n}\n"
        if !configurationFields.isEmpty {
            source += "\(access)struct \(Self.configurationTypeName) {\n\(members(configurationFields))\n}\n"
        }
        let cases = actions.map { action in
            let payload = action.parameters.isEmpty ? ""
                : "(" + action.parameters.map { "\($0.label): \($0.type.trimmedDescription)" }.joined(separator: ", ") + ")"
            return "    @TLAName(\(String(reflecting: action.formalName))) case \(action.swiftName)\(payload)"
        }
        if actions.allSatisfy(\.parameters.isEmpty) {
            source += "\(access)enum \(Self.actionTypeName): String, CaseIterable, Sendable {\n"
                + actions.map { "    case \($0.swiftName) = \(String(reflecting: $0.formalName))" }.joined(separator: "\n") + "\n}\n"
        } else {
            source += "\(access)enum \(Self.actionTypeName): Hashable, Sendable {\n\(cases.joined(separator: "\n"))\n}\n"
        }
        return Parser.parse(source: source).statements.compactMap { $0.item.as(DeclSyntax.self) }
    }

    private static func attribute(named name: String, in attributes: AttributeListSyntax) -> AttributeSyntax? {
        attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { $0.attributeName.trimmedDescription == name }
    }

    private static func actionAttribute(_ function: FunctionDeclSyntax) -> AttributeSyntax? {
        attribute(named: "Action", in: function.attributes)
    }

    private static func actionMethod(_ function: FunctionDeclSyntax, attribute: AttributeSyntax) throws -> ActionMethod {
        guard function.modifiers.contains(where: { $0.name.text == "mutating" }),
              !function.modifiers.contains(where: { $0.name.text == "static" }),
              function.signature.returnClause == nil, function.signature.effectSpecifiers == nil,
              function.genericParameterClause == nil, function.body != nil else {
            throw SourceParseDiagnostic(message: "An @Action is a mutating method with no result, throws, async or generics.",
                source: function.signature)
        }
        guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self),
              let first = arguments.first, first.label == nil,
              let formalName = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !formalName.isEmpty else {
            throw SourceParseDiagnostic(message: "Name the action's TLA+ operator first: @Action(\"Name\").", source: attribute)
        }
        if let extra = arguments.dropFirst().first {
            throw SourceParseDiagnostic(message: "Write a parameter's domain on the parameter: `@In(0...2) ballot: Int`.",
                source: extra)
        }
        var parameters: [Parameter] = []
        for parameter in function.signature.parameterClause.parameters {
            let name = (parameter.secondName ?? parameter.firstName).text
            let label = parameter.firstName.text == "_" ? name : parameter.firstName.text
            guard parameter.defaultValue == nil, parameter.ellipsis == nil, name != "_" else {
                throw SourceParseDiagnostic(message: "Name each action parameter, with no default value.", source: parameter)
            }
            var domain: ExprSyntax?
            for entry in parameter.attributes {
                guard let wrapper = entry.as(AttributeSyntax.self), wrapper.attributeName.trimmedDescription == "In",
                      let values = wrapper.arguments?.as(LabeledExprListSyntax.self), values.count == 1,
                      let value = values.first, value.label == nil, domain == nil else {
                    throw SourceParseDiagnostic(message: "An action parameter takes one attribute: its domain, `@In(values)`.",
                        source: entry)
                }
                domain = value.expression
            }
            parameters.append(Parameter(label: label, name: name, type: parameter.type, domain: domain, syntax: parameter))
        }
        return ActionMethod(function: function, formalName: formalName, swiftName: function.name.text, parameters: parameters)
    }

    private static func invariantProperty(_ variable: VariableDeclSyntax, attribute: AttributeSyntax) throws -> InvariantProperty {
        guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
              let name = arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !name.isEmpty, variable.bindingSpecifier.text == "var", variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.typeAnnotation?.type.trimmedDescription == "Bool",
              let accessors = binding.accessorBlock else {
            throw SourceParseDiagnostic(message: "An @Invariant(\"Name\") is a computed `var name: Bool { ... }`.", source: variable)
        }
        let body: CodeBlockItemListSyntax
        switch accessors.accessors {
        case .getter(let statements): body = statements
        case .accessors(let list):
            guard list.count == 1, let getter = list.first, getter.accessorSpecifier.text == "get",
                  let statements = getter.body?.statements else {
                throw SourceParseDiagnostic(message: "An @Invariant has only a getter.", source: accessors)
            }
            body = statements
        }
        return InvariantProperty(declaration: variable, name: name, body: body)
    }
}

private extension AccessorBlockSyntax {
    var getterBody: CodeBlockItemListSyntax? {
        switch accessors {
        case .getter(let statements): return statements
        case .accessors(let list):
            guard list.count == 1, let getter = list.first, getter.accessorSpecifier.text == "get" else { return nil }
            return getter.body?.statements
        }
    }

    var isObserverOnly: Bool {
        guard case .accessors(let list) = accessors else { return false }
        return list.allSatisfy { ["willSet", "didSet"].contains($0.accessorSpecifier.text) }
    }
}
