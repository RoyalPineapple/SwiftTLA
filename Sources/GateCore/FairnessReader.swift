import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    func fairness(
        _ attributes: AttributeListSyntax, hasParameters: Bool, actionScope: Scope? = nil
    ) throws(Refusal) -> (kind: Model.Fairness, projection: Expr?) {
        let mark: Gate.FairMark
        do {
            guard let read = try Gate.fairMark(in: attributes) else { return (.none, nil) }
            mark = read
        } catch { throw refuse(error.source, error.message) }
        guard !mark.each || hasParameters else {
            throw refuse(mark.attribute, "Use `@Fair` or `@Fair(.strong)`. Add `.each` only for an action with parameters.")
        }
        let kind: Model.Fairness = mark.each ? (mark.strong ? .strongEach : .weakEach) : (mark.strong ? .strong : .weak)
        guard let written = mark.projection else { return (kind, nil) }
        guard let scope = actionScope, let path = written.as(KeyPathExprSyntax.self),
            path.root == nil || path.root?.trimmedDescription == "Self" || path.root?.trimmedDescription == modelName,
            path.components.count == 1, let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
            let value = scope.member(property.declName.baseName.text, at: span(written))
        else { throw refuse(written, "Use a key path to a property of the model for action fairness.") }
        return (kind, value)
    }

    /// Resolve whole action families after the process has added its steps.
    func fairnessGroup(_ variable: VariableDeclSyntax, actions: [Model.Action], _ scope: inout Scope) throws(Refusal) -> Model.FairnessGroup {
        guard let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
            case .getter(let body)? = binding.accessorBlock?.accessors
        else { throw refuse(variable, "A fairness property gives one rule.") }
        let label = Name(name.text, tla: try ModelReader.rename(variable.attributes, self))
        return try fairnessRule(body, name: label, parameter: nil, actions: actions, methods: [], &scope)
    }

    func fairnessRule(
        _ body: CodeBlockItemListSyntax, name: Name, parameter: Model.Parameter?,
        actions: [Model.Action], methods: [FunctionDeclSyntax], _ scope: inout Scope
    ) throws(Refusal) -> Model.FairnessGroup {
        let form = "List actions in `.weak(anyOf: [.first, .second])` or `.strong(anyOf: [.first, .second])`."
        guard body.count == 1, let item = body.first,
            let call = (item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression)?.as(FunctionCallExprSyntax.self),
            let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
            call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, let argument = call.arguments.first
        else { throw refuse(body, form) }
        let kind = member.declName.baseName.text
        let strong = kind == "strong"
        let excluding = kind == "excluding"
        guard strong || kind == "weak" || excluding else { throw refuse(call, form) }
        if !excluding, argument.label == nil {
            return try projection(call, name, strong, parameter, actions, &scope)
        }
        guard call.arguments.count == 1, excluding ? (argument.label == nil && parameter == nil) : argument.label?.text == "anyOf",
            let list = argument.expression.as(ArrayExprSyntax.self), !list.elements.isEmpty else { throw refuse(argument, form) }
        var indices: [Int] = []
        for element in list.elements {
            let invocation = element.expression.as(FunctionCallExprSyntax.self)
            guard let reference = (invocation?.calledExpression ?? element.expression).as(MemberAccessExprSyntax.self),
                reference.base == nil, reference.declName.argumentNames == nil,
                let index = actions.firstIndex(where: { $0.name.swift == reference.declName.baseName.text }) else {
                throw refuse(element.expression, "Name an action or process step of this model.")
            }
            guard !indices.contains(index) else { throw refuse(element, "List each action once.") }
            if let parameter {
                guard let first = actions[index].parameters.first, let invocation,
                    let method = methods.first(where: { $0.name.text == actions[index].name.swift }),
                    let field = method.signature.parameterClause.parameters.first,
                    invocation.arguments.count == 1, invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty,
                    let passed = invocation.arguments.first,
                    passed.label?.text == (field.firstName.text == "_" ? first.name.swift : field.firstName.text),
                    passed.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter.name.swift else {
                    throw refuse(element, "Pass the fairness parameter as the first argument of each grouped action.")
                }
                guard first.type == parameter.type, samePopulation(first.domain, parameter.domain) else {
                    throw refuse(element, "The fairness parameter and each action must range over the same population.")
                }
            } else if invocation != nil { throw refuse(element, "Use a fairness method to group invocations by participant.") }
            indices.append(index)
        }
        let target: Model.FairnessGroup.Target = excluding ? .excluding : parameter.map { .each($0) } ?? .families
        return .init(name: name, strong: strong, actions: indices, span: span(call), target: target)
    }

    private func samePopulation(_ left: Model.Domain, _ right: Model.Domain) -> Bool {
        switch (left, right) {
        case (.wholeType, .wholeType): true
        case (.members(let first), .members(let second)): StmtReader.sameTest(first, second)
        default: false
        }
    }

    private func projection(
        _ call: FunctionCallExprSyntax, _ name: Name, _ strong: Bool, _ parameter: Model.Parameter?,
        _ actions: [Model.Action], _ scope: inout Scope
    ) throws(Refusal) -> Model.FairnessGroup {
        let arguments = Array(call.arguments)
        let labels = arguments.dropFirst().map { $0.label?.text }
        guard let target = arguments[0].expression.as(MemberAccessExprSyntax.self), target.base == nil,
            target.declName.argumentNames == nil, labels == ["on"] || labels == ["preserving"] || labels == ["on", "preserving"]
        else { throw refuse(call, "Name a fairness projection with `on:` or a value to preserve with `preserving:`.") }
        var family: [Int] = []
        if target.declName.baseName.text != "next" {
            guard let index = actions.firstIndex(where: { $0.name.swift == target.declName.baseName.text }) else {
                throw refuse(target, "Select an action declared by this model.")
            }
            family = [index]
        }
        var on: Expr?, preserved: Expr?
        if labels.first == "on" { on = try read(arguments[1].expression, &scope) }
        if labels.last == "preserving" {
            guard family.isEmpty, !strong else { throw refuse(call, "Only weak fairness of .next supports preserving:.") }
            preserved = try read(arguments[arguments.count - 1].expression, &scope)
        }
        return .init(name: name, strong: strong, actions: family, span: span(call),
            target: .projected(parameter: parameter, on: on, preserving: preserved))
    }
}
