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
        /// `fairness:` on the attribute: `weak`, `strong`, `weakForEach` or `strongForEach`.
        let fairness: String?
        /// `on: \Self.value`: fair only to steps that change the value.
        let fairnessProjection: ExprSyntax?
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
    /// `@Temporal("Name") var name: TemporalProperty { ... }`: read like an invariant, decoded as a temporal formula.
    let temporals: [InvariantProperty]
    /// `@Fairness(.weak)` (all of Next) or `@Fairness(.weak, of: "A", "B")` (a group) on the struct.
    package struct ModelFairness {
        let kind: String
        let actions: [String]
        let attribute: AttributeSyntax
    }
    let fairness: [ModelFairness]
    /// The start of each state property that `init` sets, by name.
    let initialValues: [String: ExprSyntax]

    package var typeName: String { model.name.text }

    /// Every part of the model the parser reads, for finding the helper functions it calls.
    var definitionNodes: [Syntax] {
        stateFields.map { Syntax($0) } + constants.map { Syntax($0) } + derived.map { Syntax($0.body) }
            + initialValues.values.map { Syntax($0) }
            + actions.map { Syntax($0.function) }
            + invariants.map { Syntax($0.declaration) } + temporals.map { Syntax($0.declaration) }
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
        var temporals: [InvariantProperty] = []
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
            if let attribute = attribute(named: "Temporal", in: variable.attributes) {
                temporals.append(try invariantProperty(variable, attribute: attribute, type: "TemporalProperty"))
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
        let initializers = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        if initializers.count > 1 {
            throw SourceParseDiagnostic(message: "A model has one `init`: it takes the configuration and sets the initial state.",
                source: initializers[1])
        }
        let initialValues = try initializers.first.map { try Self.initialValues($0, configuration: configuration) } ?? [:]
        return Self(model: model, stateFields: state, configurationFields: configuration, constants: constants,
            derived: derived, actions: actions, invariants: invariants, temporals: temporals,
            fairness: try modelFairness(model), initialValues: initialValues)
    }

    /// An `init` takes each configuration input by name and sets each state property it does not declare a value for:
    /// `self.limit = limit` stores an input; `tokens = Dictionary(...)` or `ballot = oneOf(values)` is a start.
    private static func initialValues(
        _ initializer: InitializerDeclSyntax, configuration: [MemberBlockItemSyntax]
    ) throws -> [String: ExprSyntax] {
        let inputs = Set(configuration.compactMap {
            $0.decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
        })
        let parameters = initializer.signature.parameterClause.parameters.map { ($0.firstName.text, ($0.secondName ?? $0.firstName).text) }
        guard parameters.allSatisfy({ $0.0 == $0.1 && inputs.contains($0.0) }), Set(parameters.map(\.0)) == inputs else {
            throw SourceParseDiagnostic(message: "A model's `init` takes each configuration input once, labelled with its name, "
                + "as in `init(limit: Int)`.", source: initializer.signature)
        }
        var values: [String: ExprSyntax] = [:]
        for item in initializer.body?.statements ?? [] {
            guard let assignment = Self.assignment(item),
                  let name = Self.assignedName(assignment.target) else {
                throw SourceParseDiagnostic(message: "A model's `init` only stores its inputs and sets initial state values, "
                    + "one `name = value` per line.", source: item)
            }
            if inputs.contains(name) {
                guard assignment.value.as(DeclReferenceExprSyntax.self)?.baseName.text == name else {
                    throw SourceParseDiagnostic(message: "Store a configuration input as it is given: `self.\(name) = \(name)`.",
                        source: item)
                }
                continue
            }
            guard values.updateValue(assignment.value, forKey: name) == nil else {
                throw SourceParseDiagnostic(message: "Set '\(name)' once in `init`.", source: item)
            }
        }
        return values
    }

    /// The kind a fairness argument names: `.weak`, `.strong`, `.weakForEach` or `.strongForEach`.
    private static func fairnessKind(_ expression: ExprSyntax) throws -> String {
        guard let kind = expression.as(MemberAccessExprSyntax.self), kind.base == nil,
              ["weak", "strong", "weakForEach", "strongForEach"].contains(kind.declName.baseName.text) else {
            throw SourceParseDiagnostic(message: "Fairness is `.weak`, `.strong`, `.weakForEach` or `.strongForEach`.",
                source: expression)
        }
        return kind.declName.baseName.text
    }

    private static func modelFairness(_ model: StructDeclSyntax) throws -> [ModelFairness] {
        try model.attributes.compactMap { $0.as(AttributeSyntax.self) }
            .filter { $0.attributeName.trimmedDescription == "Fairness" }
            .map { attribute in
                let arguments = Array(attribute.arguments?.as(LabeledExprListSyntax.self) ?? [])
                guard let first = arguments.first, first.label == nil,
                      arguments.dropFirst().enumerated().allSatisfy({ $0.offset == 0 ? $0.element.label?.text == "of" : $0.element.label == nil })
                else {
                    throw SourceParseDiagnostic(message: "Write model fairness as `@Fairness(.weak)` or "
                        + "`@Fairness(.weak, of: \"Send\", \"Receive\")`.", source: attribute)
                }
                let kind = try fairnessKind(first.expression)
                let actions = try arguments.dropFirst().map { argument -> String in
                    guard let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                        throw SourceParseDiagnostic(message: "Name each action of a fairness group by its TLA+ name.",
                            source: argument)
                    }
                    return name
                }
                if actions.isEmpty, kind.hasSuffix("ForEach") {
                    throw SourceParseDiagnostic(message: "`\(kind)` is for a group: name its actions with `of:`.", source: attribute)
                }
                return ModelFairness(kind: kind, actions: actions, attribute: attribute)
            }
    }

    private static func assignment(_ item: CodeBlockItemSyntax) -> (target: ExprSyntax, value: ExprSyntax)? {
        let expression: ExprSyntax? = switch item.item {
        case .expr(let expression): expression
        case .stmt(let statement): statement.as(ExpressionStmtSyntax.self)?.expression
        default: nil
        }
        if let infix = expression?.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression?.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let elements = Array(sequence.elements)
        guard elements[1].is(AssignmentExprSyntax.self) else { return nil }
        return (elements[0], elements[2])
    }

    private static func assignedName(_ target: ExprSyntax) -> String? {
        if let reference = target.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        guard let member = target.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return nil }
        return member.declName.baseName.text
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
        let extras = Array(arguments.dropFirst())
        guard extras.map({ $0.label?.text }) == [] || extras.map({ $0.label?.text }) == ["fairness"]
                || extras.map({ $0.label?.text }) == ["fairness", "on"] else {
            throw SourceParseDiagnostic(message: "After its name an @Action takes only `fairness: .weak` and, to be fair only "
                + "to steps that change a value, `on: \\Self.value`; write a parameter's domain on the parameter: "
                + "`@In(0...2) ballot: Int`.", source: extras[0])
        }
        let fairness = try extras.first.map { try fairnessKind($0.expression) }
        let fairnessProjection = extras.dropFirst().first?.expression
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
        return ActionMethod(function: function, formalName: formalName, swiftName: function.name.text, parameters: parameters,
            fairness: fairness, fairnessProjection: fairnessProjection)
    }

    private static func invariantProperty(
        _ variable: VariableDeclSyntax, attribute: AttributeSyntax, type: String = "Bool"
    ) throws -> InvariantProperty {
        let kind = type == "Bool" ? "@Invariant" : "@Temporal"
        guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
              let name = arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !name.isEmpty, variable.bindingSpecifier.text == "var", variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.typeAnnotation?.type.trimmedDescription == type,
              let accessors = binding.accessorBlock else {
            throw SourceParseDiagnostic(message: "An \(kind)(\"Name\") is a computed `var name: \(type) { ... }`.", source: variable)
        }
        let body: CodeBlockItemListSyntax
        switch accessors.accessors {
        case .getter(let statements): body = statements
        case .accessors(let list):
            guard list.count == 1, let getter = list.first, getter.accessorSpecifier.text == "get",
                  let statements = getter.body?.statements else {
                throw SourceParseDiagnostic(message: "An \(kind) has only a getter.", source: accessors)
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
