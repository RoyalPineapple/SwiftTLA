import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// A model written as one Swift struct. Stored properties declare configuration and state,
/// mutating methods declare actions and marked getters declare the checks.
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

    struct CheckingProperty {
        enum Role: String {
            case assumption = "Assumption"
            case constraint = "Constraint"
            case symmetry = "Symmetry"
            case invariant = "Invariant"
            case reachable = "Reachable"
            case temporal = "Temporal"
            case fairness = "Fairness"

            var result: String {
                switch self {
                case .temporal: "TemporalProperty"
                case .symmetry: "Set<Element>"
                case .fairness: "FairnessRule<Action>"
                default: "Bool"
                }
            }
        }

        let role: Role
        let declaration: DeclSyntax
        let parameters: [Parameter]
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
    let properties: [CheckingProperty]
    /// The start of each state property that `init` sets, by name.
    let initialValues: [String: ExprSyntax]

    package var typeName: String { model.name.text }

    /// Every part of the model the parser reads, for finding the helper functions it calls.
    var definitionNodes: [Syntax] {
        stateFields.map { Syntax($0) } + constants.map { Syntax($0) } + derived.map { Syntax($0.body) }
            + initialValues.values.map { Syntax($0) }
            + actions.map { Syntax($0.function) }
            + properties.map { Syntax($0.declaration) }
            + refinementProperties.map { Syntax($0) }
    }
    package static let stateTypeName = "State"
    package static let configurationTypeName = "Configuration"
    package static let actionTypeName = "Action"

    package var header: SpecTypeHeader {
        SpecTypeHeader(state: actions.isEmpty ? nil : Self.stateTypeName, actions: actions.isEmpty ? nil : Self.actionTypeName,
            configuration: configurationFields.isEmpty ? nil : Self.configurationTypeName, effects: nil, name: nil, domains: nil)
    }

    /// A stateless assumption module has no action methods or generated State.
    static func recognizes(_ model: StructDeclSyntax) -> Bool {
        model.memberBlock.members.contains { member in
            if let function = member.decl.as(FunctionDeclSyntax.self) { return actionAttribute(function) != nil }
            guard let property = member.decl.as(VariableDeclSyntax.self) else { return false }
            return attribute(named: "Assumption", in: property.attributes) != nil
                || attribute(named: "Constraint", in: property.attributes) != nil
        }
    }

    package static func read(_ declaration: some DeclGroupSyntax) throws -> Self? {
        guard let model = declaration.as(StructDeclSyntax.self), recognizes(model) else { return nil }
        let members = model.memberBlock.members
        var state: [MemberBlockItemSyntax] = []
        var configuration: [MemberBlockItemSyntax] = []
        var constants: [VariableDeclSyntax] = []
        var derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)] = []
        var actions: [ActionMethod] = []
        var properties: [CheckingProperty] = []
        for member in members {
            if let marker = controlAttribute(in: member.decl) {
                guard let variable = member.decl.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "var",
                      variable.bindings.count == 1, variable.bindings.first?.accessorBlock == nil,
                      !variable.modifiers.contains(where: { $0.name.text == "static" }) else {
                    throw SourceParseDiagnostic(message: "Put @Control on a stored var of a @TLAModel struct.", source: marker)
                }
            }
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                if let property = try checkingDeclaration(member.decl, attributes: function.attributes) {
                    properties.append(property)
                } else if let attribute = actionAttribute(function) {
                    actions.append(try actionMethod(function, attribute: attribute))
                }
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            if let refinement = attribute(named: "Refinement", in: variable.attributes) {
                guard try checkingDeclaration(member.decl, attributes: variable.attributes) == nil,
                      variable.attributes.compactMap({ $0.as(AttributeSyntax.self) })
                        .filter({ SourceDeclarationTypes.attributeName($0) == "Refinement" }).count == 1 else {
                    throw SourceParseDiagnostic(message: "Give a refinement property only one checking role.", source: refinement)
                }
                continue
            }
            if let property = try checkingDeclaration(member.decl, attributes: variable.attributes) {
                properties.append(property)
                continue
            }
            // A `static let` with a value is a constant; it can also name a parameter's domain, `@In(ballots)`.
            if variable.modifiers.contains(where: { $0.name.text == "static" }) {
                if variable.bindingSpecifier.text == "let", variable.bindings.count == 1,
                   variable.bindings.first?.initializer != nil {
                    constants.append(variable)
                }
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
        if actions.isEmpty {
            if let field = state.first {
                throw SourceParseDiagnostic(message: "A model with stored state needs an @Action method.", source: field)
            }
            if let property = properties.first(where: { $0.role != .assumption }) {
                throw SourceParseDiagnostic(message: "A model without actions can only check @Assumption properties.", source: property.declaration)
            }
        }
        let initializers = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        if initializers.count > 1 {
            throw SourceParseDiagnostic(message: "A model has one `init`: it takes the configuration and sets the initial state.",
                source: initializers[1])
        }
        let initialValues = try initializers.first.map { try Self.initialValues($0, configuration: configuration) } ?? [:]
        return Self(model: model, stateFields: state, configurationFields: configuration, constants: constants,
            derived: derived, actions: actions, properties: properties,
            initialValues: initialValues)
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

    private static func assignment(_ item: CodeBlockItemSyntax) -> (target: ExprSyntax, value: ExprSyntax)? {
        let expression: ExprSyntax? = switch item.item {
        case .expr(let expression): expression
        case .stmt(let statement): statement.as(ExpressionStmtSyntax.self)?.expression
        default: nil
        }
        guard let expression else { return nil }
        return splitAssignment(expression)
    }

    /// The parser can return either a folded assignment or a flat sequence of operators.
    static func splitAssignment(_ expression: ExprSyntax) -> (target: ExprSyntax, value: ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count >= 3 else { return nil }
        let elements = Array(sequence.elements)
        guard elements[1].is(AssignmentExprSyntax.self) else { return nil }
        let value = elements.count == 3 ? elements[2] : ExprSyntax(sequence.with(\.elements, ExprListSyntax(elements.dropFirst(2))))
        return (elements[0], value)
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
        let publicState = stateFields.filter { Self.controlAttribute(in: $0.decl) == nil }
        var source = actions.isEmpty ? "" : "\(access)struct \(Self.stateTypeName) {\n\(members(publicState))\n}\n"
        if !configurationFields.isEmpty {
            source += "\(access)struct \(Self.configurationTypeName) {\n\(members(configurationFields))\n}\n"
        }
        let cases = actions.map { action in
            let payload = action.parameters.isEmpty ? ""
                : "(" + action.parameters.map { "\($0.label): \($0.type.trimmedDescription)" }.joined(separator: ", ") + ")"
            return "    @TLAName(\(String(reflecting: action.formalName))) case \(action.swiftName)\(payload)"
        }
        let hasFairness = properties.contains { $0.role == .fairness }
        let conformance = hasFairness ? ", SwiftTLA.FairnessAction" : ""
        let selectors = hasFairness ? fairnessTargets(access: access) : ""
        if !actions.isEmpty && actions.allSatisfy(\.parameters.isEmpty) {
            source += "\(access)enum \(Self.actionTypeName): String, CaseIterable, Sendable\(conformance) {\n"
                + actions.map { "    case \($0.swiftName) = \(String(reflecting: $0.formalName))" }.joined(separator: "\n")
                + "\n\(selectors)}\n"
        } else if !actions.isEmpty {
            source += "\(access)enum \(Self.actionTypeName): Hashable, Sendable\(conformance) {\n\(cases.joined(separator: "\n"))\n\(selectors)}\n"
        }
        if !actions.isEmpty { source += Self.enablednessDeclarations }
        return Parser.parse(source: source).statements.compactMap { $0.item.as(DeclSyntax.self) }
    }

    static func attribute(named name: String, in attributes: AttributeListSyntax) -> AttributeSyntax? {
        attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { SourceDeclarationTypes.attributeName($0) == name }
    }

    private static func controlAttribute(in declaration: DeclSyntax) -> AttributeSyntax? {
        guard let attributed = declaration.asProtocol(WithAttributesSyntax.self) else { return nil }
        return attribute(named: "Control", in: attributed.attributes)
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
        let parameters = try parameters(of: function)
        return ActionMethod(function: function, formalName: formalName, swiftName: function.name.text, parameters: parameters,
            fairness: fairness, fairnessProjection: fairnessProjection)
    }

    private static func parameters(of function: FunctionDeclSyntax) throws -> [Parameter] {
        var parameters: [Parameter] = []
        for parameter in function.signature.parameterClause.parameters {
            let name = (parameter.secondName ?? parameter.firstName).text
            let label = parameter.firstName.text == "_" ? name : parameter.firstName.text
            guard parameter.defaultValue == nil, parameter.ellipsis == nil, name != "_" else {
                throw SourceParseDiagnostic(message: "Name each parameter, with no default value.", source: parameter)
            }
            var domain: ExprSyntax?
            for entry in parameter.attributes {
                guard let wrapper = entry.as(AttributeSyntax.self), wrapper.attributeName.trimmedDescription == "In",
                      let values = wrapper.arguments?.as(LabeledExprListSyntax.self), values.count == 1,
                      let value = values.first, value.label == nil, domain == nil else {
                    throw SourceParseDiagnostic(message: "A parameter takes one attribute: its domain, `@In(values)`.",
                        source: entry)
                }
                domain = value.expression
            }
            parameters.append(Parameter(label: label, name: name, type: parameter.type, domain: domain, syntax: parameter))
        }
        return parameters
    }

    private static func checkingDeclaration(_ declaration: DeclSyntax, attributes: AttributeListSyntax) throws -> CheckingProperty? {
        var property: CheckingProperty?
        for entry in attributes {
            guard let attribute = entry.as(AttributeSyntax.self) else { continue }
            guard let kind = SourceDeclarationTypes.attributeName(attribute) else {
                if attribute.attributeName.as(MemberTypeSyntax.self)?.name.sourceIdentifierName == "Fairness" {
                    throw SourceParseDiagnostic(message: "Use @Fairness or @SwiftTLAMacros.Fairness.", source: attribute)
                }
                continue
            }
            guard let role = CheckingProperty.Role(rawValue: kind) else { continue }
            guard property == nil else {
                throw SourceParseDiagnostic(message: "Give each checking property only one role.", source: attribute)
            }
            let identifier: TokenSyntax
            let body: CodeBlockItemListSyntax
            let parameters: [Parameter]
            if let function = declaration.as(FunctionDeclSyntax.self) {
                guard role == .temporal || role == .fairness, actionAttribute(function) == nil,
                      !function.modifiers.contains(where: { ["static", "mutating"].contains($0.name.text) }),
                      function.genericParameterClause == nil, function.signature.effectSpecifiers == nil,
                      function.signature.parameterClause.parameters.count == 1,
                      function.signature.returnClause?.type.trimmedDescription == role.result,
                      let statements = function.body?.statements else {
                    throw SourceParseDiagnostic(message: "Use @Temporal or @Fairness on a nonmutating method "
                        + "with one parameter and result \(role.result).", source: function.signature)
                }
                identifier = function.name
                body = statements
                parameters = try Self.parameters(of: function)
            } else {
                guard let variable = declaration.as(VariableDeclSyntax.self), !variable.modifiers.contains(where: { $0.name.text == "static" }),
                      variable.bindingSpecifier.text == "var", variable.bindings.count == 1, let binding = variable.bindings.first,
                      let token = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let type = binding.typeAnnotation?.type,
                      role == .symmetry || type.trimmedDescription == role.result,
                      let statements = binding.accessorBlock?.getterBody else {
                    throw SourceParseDiagnostic(message: "@\(kind) requires an instance `var name: \(role.result) { ... }` with only a getter.",
                        source: declaration)
                }
                identifier = token
                body = statements
                parameters = []
            }
            let arguments = attribute.arguments?.as(LabeledExprListSyntax.self) ?? []
            let name: String
            switch role {
            case .invariant, .reachable, .temporal, .symmetry:
                guard arguments.count == 1, let first = arguments.first, first.label == nil,
                      let label = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !label.isEmpty else {
                    throw SourceParseDiagnostic(message: "Name the property as @\(kind)(\"Name\").", source: attribute)
                }
                name = label
            case .assumption, .constraint, .fairness:
                guard arguments.isEmpty else {
                    throw SourceParseDiagnostic(message: "@\(kind) takes no arguments.", source: attribute)
                }
                name = identifier.sourceIdentifierName
            }
            property = CheckingProperty(role: role, declaration: declaration, parameters: parameters, name: name, body: body)
        }
        return property
    }
}

extension AccessorBlockSyntax {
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
