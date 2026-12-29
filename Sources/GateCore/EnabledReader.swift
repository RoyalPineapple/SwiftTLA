import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    package struct EnabledSelection {
        package enum Target {
            case input(Int)
            case turn(OwnerSite)
        }

        package let target: Target
        package let argument: (value: ExprSyntax, type: TypeSyntax)?
    }

    private static func single(_ invocation: FunctionCallExprSyntax) -> LabeledExprSyntax? {
        guard invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty,
              invocation.arguments.count == 1 else { return nil }
        return invocation.arguments.first
    }

    private static func spelling(_ name: TokenSyntax) -> String { Name.unescaped(name.text) }

    /// A declaration can require its holder's scope before a role is
    /// resolved. Reading the request gives no authority to name a site.
    private static func enabledRequest(
        _ call: FunctionCallExprSyntax
    ) throws(HeaderError) -> (name: String, step: ExprSyntax, invocation: FunctionCallExprSyntax?) {
        guard let query = single(call), query.label == nil else {
            throw HeaderError(message: "Use isEnabled(.action(.step)).", source: call)
        }
        guard let selection = query.expression.as(FunctionCallExprSyntax.self),
              let selector = selection.calledExpression.as(MemberAccessExprSyntax.self), selector.base == nil,
              selector.declName.baseName.text == "action", let selected = single(selection), selected.label == nil else {
            throw HeaderError(message: "Use .action with a case of this model's Action.", source: query.expression)
        }
        let step = selected.expression
        let invocation = step.as(FunctionCallExprSyntax.self)
        guard let member = (invocation?.calledExpression ?? step).as(MemberAccessExprSyntax.self),
              member.base == nil || member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Action",
              member.declName.argumentNames == nil else {
            throw HeaderError(message: "Select a generated Action case of this model.", source: step)
        }
        return (spelling(member.declName.baseName), step, invocation)
    }

    /// Keep a potentially inherited use on the actual owner while the macro
    /// cannot see siblings. Local inputs and process steps retain precedence.
    package static func needsEnabledOwner(_ call: FunctionCallExprSyntax, header: ModelHeader) -> Bool {
        guard let request = try? enabledRequest(call) else { return false }
        return !header.inputs.declaresOperation(request.name)
    }

    /// Inputs retain their authored IDs. A local, unbound turn selects exactly one
    /// checked site, even when the owner carries other roles' processes.
    /// The caller checks the argument in its own expression context.
    package static func enabledSelection(
        _ call: FunctionCallExprSyntax, in inputs: [ActionHeader], turns: [EnabledSite] = []
    ) throws(HeaderError) -> EnabledSelection {
        let (name, step, invocation) = try enabledRequest(call)
        let local = turns.filter { $0.site.path.isEmpty && $0.name == name }
        let sites = local.isEmpty && !inputs.contains(where: { $0.name.unescapedSwift == name })
            ? turns.filter { $0.name == name } : local
        if sites.count > 1 {
            let paths = sites.map(\.qualified).sorted().joined(separator: ", ")
            throw HeaderError(message: "Ambiguous enabled step: \(paths). Select one unique site.", source: step)
        }
        if !sites.isEmpty {
            guard sites.count == 1, let site = sites.first, invocation == nil,
                  !inputs.contains(where: { $0.name.unescapedSwift == name }) else {
                throw HeaderError(message: "Select a unique process step without a binding.", source: step)
            }
            return EnabledSelection(target: .turn(site.site), argument: nil)
        }
        guard let index = inputs.firstIndex(where: { $0.name.unescapedSwift == name }) else {
            throw HeaderError(message: "Select a generated Action case of this model.", source: step)
        }
        let parameters = inputs[index].parameters
        if parameters.isEmpty, invocation == nil { return EnabledSelection(target: .input(index), argument: nil) }
        guard parameters.count <= 1 else {
            throw HeaderError(message: "Select an action with at most one parameter.", source: step)
        }
        guard let parameter = parameters.first, let invocation, let argument = single(invocation),
              argument.label.map(spelling) == Name.unescaped(parameter.label) else {
            throw HeaderError(message: "Supply the generated Action case's declared arguments and labels.", source: step)
        }
        return EnabledSelection(target: .input(index), argument: (argument.expression, parameter.type))
    }
}

extension ExprReader {
    func enabled(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        let selection: Gate.EnabledSelection
        do {
            selection = try Gate.enabledSelection(call, in: selectedActions, turns: selectedTurns)
        } catch {
            throw refuse(error.source, error.message)
        }
        let id: ActionID
        switch selection.target {
        case .input(let index): id = ActionID(index)
        case .turn(let site):
            recordTurnSelection?(site.action)
            id = ActionID(site.action)
        }
        guard let argument = selection.argument else { return .enabled(id, [], probe: .acceptance, at: span(call)) }
        let type = try TypeReader(expressions: self).read(argument.type)
        let value = try read(argument.value, &scope, expecting: type)
        guard value.type == type else { throw refuse(argument.value, "This action takes a value of type \(type).") }
        return .enabled(id, [value], probe: .acceptance, at: span(call))
    }
}
