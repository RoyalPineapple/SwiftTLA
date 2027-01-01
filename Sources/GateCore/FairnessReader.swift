import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    package static func fixedFairnessDomain(_ parameter: String) -> String {
        "Fairness for each participant requires a fixed domain for `\(parameter)`. Use constants or settings in `@In`."
    }
}

extension ExprReader {
    func fairnessRule(
        _ body: CodeBlockItemListSyntax, check: Gate.CheckingDeclaration, parameter: Model.Parameter?,
        actions: [Model.Action], _ scope: inout Scope
    ) throws(Refusal) -> Model.FairnessGroup {
        guard let rule = check.fairness, let call = Gate.FairnessSelection.call(in: body) else {
            throw refuse(body, "Missing a checked fairness selection.")
        }
        var indices: [Int] = []
        for name in rule.actions {
            guard let index = actions.firstIndex(where: { $0.name.unescapedSwift == name }) else {
                throw refuse(call, "Name an action or process step of this model.")
            }
            if case .group = rule.target, let parameter {
                guard let first = actions[index].parameters.first, first.type == parameter.type,
                      samePopulation(first.domain, parameter.domain) else {
                    throw refuse(call, "The fairness parameter and each action must range over the same population.")
                }
            }
            indices.append(index)
        }
        let target: Model.FairnessGroup.Target
        switch rule.target {
        case .excluding: target = .excluding
        case .group: target = parameter.map { .each($0) } ?? .families
        case .projection(let on, let preserving):
            // The machine builds, and TLC has checked, a projected promise for each participant of a Bool or plain enum only.
            if let parameter, parameter.type != .bool, !parameter.type.isPlainEnumeration {
                throw Refusal(message: "A projection parameter ranges over a plain enum or Bool.", span: parameter.span)
            }
            let arguments = Array(call.arguments)
            var observed: Expr?, unchanged: Expr?
            if let on { observed = try read(arguments[on].expression, &scope) }
            if let preserving { unchanged = try read(arguments[preserving].expression, &scope) }
            target = .projected(parameter: parameter, on: observed, preserving: unchanged)
        }
        return .init(name: check.name, strong: rule.strong, actions: indices, span: span(call), target: target)
    }

    private func samePopulation(_ left: Model.Domain, _ right: Model.Domain) -> Bool {
        switch (left, right) {
        case (.wholeType, .wholeType), (.sentByHolder, .sentByHolder): true
        case (.members(let first), .members(let second)): StmtReader.sameTest(first, second)
        default: false
        }
    }
}
