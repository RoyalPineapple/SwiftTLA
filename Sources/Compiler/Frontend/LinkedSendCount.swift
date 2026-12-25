import SwiftSyntax
import SwiftTLACompilerSupport

/// The most messages one step of a holder can say on each of its links, read from the step's method: what the step's
/// `_sends` reports, so that a step waits for room for all of them before it runs (room first). It counts as the gate
/// counts a step's sends (`Stmt.mostMessages`), on the statements the gate lets a step hold: statements in order add
/// up, an `if` or a `switch` counts its largest arm, a `guard`'s `else` leaves the step, and a call of one of the
/// model's own helpers counts the helper's body. `$m.send(...)` is one message on the link `m`; `outputs.x(...)` is
/// one on port 0, the model's own outputs.
package struct LinkedSendCount {
    /// The links, in port order from port 1.
    let links: [String]
    /// The model's own methods by name, each with its argument labels: the helpers a step may call. Two methods can
    /// share a name, such as an action `step()` and a helper `step(_:)`, so a call picks the one its labels match.
    let helpers: [String: [FunctionDeclSyntax]]

    package init(links: [String], in model: StructDeclSyntax) {
        self.links = links
        var helpers: [String: [FunctionDeclSyntax]] = [:]
        for member in model.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self) else { continue }
            helpers[function.name.sourceIdentifierName, default: []].append(function)
        }
        self.helpers = helpers
    }

    /// The model's `@Action` method of this name, the one a step of the action runs, even when a helper shares its name.
    package static func action(named action: String, in model: StructDeclSyntax) -> FunctionDeclSyntax? {
        let named = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .filter { $0.name.sourceIdentifierName == action }
        return named.first { StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil } ?? named.first
    }

    /// The helper a call names: by its name, then by its argument labels when two helpers share the name.
    private func helper(_ name: String, labels: [String]) -> FunctionDeclSyntax? {
        guard let named = helpers[name] else { return nil }
        if named.count == 1 { return named[0] }
        return named.first { function in
            function.signature.parameterClause.parameters.map { $0.firstName.text == "_" ? "" : $0.firstName.text } == labels
        }
    }

    /// Port 0, then one count per link.
    package func most(in function: FunctionDeclSyntax) -> [Int] {
        most(in: function.body?.statements, depth: 0)
    }

    private var none: [Int] { Array(repeating: 0, count: links.count + 1) }

    private func most(in statements: CodeBlockItemListSyntax?, depth: Int) -> [Int] {
        var total = none
        for item in statements ?? [] {
            if item.item.is(GuardStmtSyntax.self) { continue }
            let counted: [Int]
            if let expression = Self.expression(of: item) {
                counted = most(in: expression, depth: depth)
            } else if let variable = item.item.as(VariableDeclSyntax.self) {
                counted = variable.bindings.compactMap(\.initializer).map { most(in: $0.value, depth: depth) }
                    .reduce(none, Self.adding)
            } else {
                counted = none
            }
            total = Self.adding(total, counted)
        }
        return total
    }

    private func most(in expression: ExprSyntax, depth: Int) -> [Int] {
        var expression = expression
        while true {
            if let attempt = expression.as(TryExprSyntax.self) { expression = attempt.expression; continue }
            if let wait = expression.as(AwaitExprSyntax.self) { expression = wait.expression; continue }
            break
        }
        if let branch = expression.as(IfExprSyntax.self) {
            let otherwise: [Int] = switch branch.elseBody {
            case .ifExpr(let next): most(in: ExprSyntax(next), depth: depth)
            case .codeBlock(let block): most(in: block.statements, depth: depth)
            case nil: none
            }
            return Self.larger(most(in: branch.body.statements, depth: depth), otherwise)
        }
        if let choice = expression.as(SwitchExprSyntax.self) {
            return choice.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
                .map { most(in: $0.statements, depth: depth) }.reduce(none, Self.larger)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return none }
        let labels = call.arguments.map { $0.label?.text ?? "" }
        // A send to one copy: `$ms[id]?.send(...)`.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "send",
           let keyed = access.base?.as(OptionalChainingExprSyntax.self)?.expression.as(SubscriptCallExprSyntax.self),
           let target = Self.target(keyed.calledExpression), target.hasPrefix("$"),
           let link = links.firstIndex(of: String(target.dropFirst())) {
            var counted = none
            counted[link + 1] = 1
            return counted
        }
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base,
           let target = Self.target(base) {
            if access.declName.baseName.text == "send", target.hasPrefix("$"), let link = links.firstIndex(of: String(target.dropFirst())) {
                var counted = none
                counted[link + 1] = 1
                return counted
            }
            if target == "outputs" {
                var counted = none
                counted[0] = 1
                return counted
            }
            if target == "self", depth < 16,
               let helper = helper(access.declName.baseName.sourceIdentifierName, labels: labels) {
                return most(in: helper.body?.statements, depth: depth + 1)
            }
            return none
        }
        if let name = call.calledExpression.as(DeclReferenceExprSyntax.self).map({ $0.baseName.sourceIdentifierName }),
           let helper = helper(name, labels: labels), depth < 16 {
            return most(in: helper.body?.statements, depth: depth + 1)
        }
        return none
    }

    /// What a send or a call is made on: `$m`, `outputs` or `self`, written bare or after `self.` (`self.$m`).
    private static func target(_ base: ExprSyntax) -> String? {
        if let reference = base.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        if let access = base.as(MemberAccessExprSyntax.self),
           access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
            return access.declName.baseName.text
        }
        return nil
    }

    private static func expression(of item: CodeBlockItemSyntax) -> ExprSyntax? {
        if let expression = item.item.as(ExprSyntax.self) { return expression }
        return item.item.as(ExpressionStmtSyntax.self)?.expression
    }

    private static func adding(_ left: [Int], _ right: [Int]) -> [Int] { zip(left, right).map(+) }
    private static func larger(_ left: [Int], _ right: [Int]) -> [Int] { zip(left, right).map(max) }
}
