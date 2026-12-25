import SwiftSyntax

/// The most messages one step of a holder can say on each of its links, read from the step's method: what the step's
/// `_sends` reports, so that a step waits for room for all of them before it runs (room first). It counts as the gate
/// counts a step's sends (`Stmt.mostMessages`), on the statements the gate lets a step hold: statements in order add
/// up, an `if` or a `switch` counts its largest arm, a `guard`'s `else` leaves the step, and a call of one of the
/// model's own helpers counts the helper's body. `$m.send(...)` is one message on the link `m`; `outputs.x(...)` is
/// one on port 0, the model's own outputs. A call into an owned member, `m.ring()`, makes as many outputs as the member's
/// action can (`_swiftTLAMostOutputs_ring`, which the member's macro writes), and the model's `@Outputs(of:)` method
/// takes each: the call counts the method's count that many times.
package struct LinkedSendCount {
    /// The links, in port order from port 1.
    let links: [String]
    /// The model's own methods by name: the helpers a step may call.
    let helpers: [String: FunctionDeclSyntax]
    /// Each owned member's type and the method that takes its outputs, by role.
    let owned: [String: (type: String, handler: FunctionDeclSyntax?)]
    /// Each owned member's links that the model gives it, by role: its own name for the link, and the model's link.
    let given: [String: [(label: String, target: String)]]

    package init(links: [String], owned: [String: (type: String, handler: FunctionDeclSyntax?)] = [:],
                 given: [String: [(label: String, target: String)]] = [:], in model: StructDeclSyntax) {
        self.links = links
        self.owned = owned
        self.given = given
        var helpers: [String: FunctionDeclSyntax] = [:]
        for member in model.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) { helpers[function.name.text] = function }
        }
        self.helpers = helpers
    }

    /// Port 0, then one count per link.
    package func most(in function: FunctionDeclSyntax) -> [Count] {
        most(in: function.body?.statements, depth: 0)
    }

    /// What one output of an owned member makes: the count of the method that takes it, or nothing.
    package func most(ofOutputOf role: String) -> [Count] {
        owned[role]?.handler.map { most(in: $0.body?.statements, depth: 1) } ?? none
    }

    /// What the owned member `role` sends on the links the model gives it, where `sends(label)` counts its sends on
    /// its own link `label`: each goes on the model's link it is given (`_LinkedHolding.forward`).
    package func given(to role: String, _ sends: (String) -> String) -> [Count] {
        var counted = none
        for link in given[role] ?? [] {
            guard let port = links.firstIndex(of: link.target) else { continue }
            counted[port + 1] += .expression(sends(link.label))
        }
        return counted
    }

    /// What a call of the owned member `role`'s action `action` makes: each output taken by the model's method, and
    /// what the member sends on the links the model gives it.
    private func call(of action: String, on role: String, type: String) -> [Count] {
        let outputs = most(ofOutputOf: role).map { $0.times("\(type)._swiftTLAMostOutputs_\(action)") }
        let sent = given(to: role) { label in
            "SwiftTLA._givenSends(\(type).self, action: \(String(reflecting: action)), onLink: \(String(reflecting: label)))"
        }
        return Self.adding(outputs, sent)
    }

    package var none: [Count] { Array(repeating: .known(0), count: links.count + 1) }

    /// A count of messages on one port: a number, or a Swift expression of the members' counts.
    package enum Count: CustomStringConvertible, Equatable {
        case known(Int)
        case expression(String)

        package var description: String {
            switch self {
            case .known(let count): String(count)
            case .expression(let text): text
            }
        }

        package static func + (left: Self, right: Self) -> Self {
            switch (left, right) {
            case (.known(let left), .known(let right)): .known(left + right)
            case (.known(0), let other), (let other, .known(0)): other
            default: .expression("(\(left) + \(right))")
            }
        }

        static func += (left: inout Self, right: Self) {
            left = left + right
        }

        static func larger(_ left: Self, _ right: Self) -> Self {
            switch (left, right) {
            case (.known(let left), .known(let right)): .known(max(left, right))
            case (.known(0), let other), (let other, .known(0)): other
            default: left == right ? left : .expression("Swift.max(\(left), \(right))")
            }
        }

        /// `self` taken `times` times.
        package func times(_ times: String) -> Self {
            switch self {
            case .known(0): .known(0)
            case .known(1): .expression(times)
            default: .expression("(\(times) * \(self))")
            }
        }
    }

    private func most(in statements: CodeBlockItemListSyntax?, depth: Int) -> [Count] {
        var total = none
        for item in statements ?? [] {
            if item.item.is(GuardStmtSyntax.self) { continue }
            let counted: [Count]
            if let expression = Self.expression(of: item) {
                counted = most(in: expression, depth: depth)
            } else if let variable = item.item.as(VariableDeclSyntax.self) {
                counted = variable.bindings.compactMap(\.initializer).map { most(in: $0.value, depth: depth) }
                    .reduce(into: none) { $0 = Self.adding($0, $1) }
            } else {
                counted = none
            }
            total = Self.adding(total, counted)
        }
        return total
    }

    private func most(in expression: ExprSyntax, depth: Int) -> [Count] {
        var expression = expression
        while true {
            if let attempt = expression.as(TryExprSyntax.self) { expression = attempt.expression; continue }
            if let wait = expression.as(AwaitExprSyntax.self) { expression = wait.expression; continue }
            break
        }
        if let branch = expression.as(IfExprSyntax.self) {
            let otherwise: [Count] = switch branch.elseBody {
            case .ifExpr(let next): most(in: ExprSyntax(next), depth: depth)
            case .codeBlock(let block): most(in: block.statements, depth: depth)
            case nil: none
            }
            return Self.larger(most(in: branch.body.statements, depth: depth), otherwise)
        }
        if let choice = expression.as(SwitchExprSyntax.self) {
            return choice.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
                .map { most(in: $0.statements, depth: depth) }.reduce(into: none) { $0 = Self.larger($0, $1) }
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return none }
        // A send to one copy: `$ms[id]?.send(...)`.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "send",
           let keyed = access.base?.as(OptionalChainingExprSyntax.self)?.expression.as(SubscriptCallExprSyntax.self),
           let target = keyed.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text, target.hasPrefix("$"),
           let link = links.firstIndex(of: String(target.dropFirst())) {
            var counted = none
            counted[link + 1] = .known(1)
            return counted
        }
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           let base = access.base?.as(DeclReferenceExprSyntax.self) {
            let target = base.baseName.text
            if access.declName.baseName.text == "send", target.hasPrefix("$"), let link = links.firstIndex(of: String(target.dropFirst())) {
                var counted = none
                counted[link + 1] = .known(1)
                return counted
            }
            if target == "outputs" {
                var counted = none
                counted[0] = .known(1)
                return counted
            }
            if target == "self", let helper = helpers[access.declName.baseName.text], depth < 16 {
                return most(in: helper.body?.statements, depth: depth + 1)
            }
            if let member = owned[target] {
                return self.call(of: access.declName.baseName.text, on: target, type: member.type)
            }
            return none
        }
        // `ms[id]?.ring()` or `ms[id]!.ring()`: a call into one of the owned copies `ms`.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           let keyed = (access.base?.as(OptionalChainingExprSyntax.self)?.expression
                ?? access.base?.as(ForceUnwrapExprSyntax.self)?.expression)?.as(SubscriptCallExprSyntax.self),
           let role = keyed.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text, let member = owned[role] {
            return self.call(of: access.declName.baseName.text, on: role, type: member.type)
        }
        // `self.m.ring()`: a call into the owned member `m`.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           let inner = access.base?.as(MemberAccessExprSyntax.self),
           inner.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
           let member = owned[inner.declName.baseName.text] {
            return self.call(of: access.declName.baseName.text, on: inner.declName.baseName.text, type: member.type)
        }
        if let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
           let helper = helpers[name], depth < 16 {
            return most(in: helper.body?.statements, depth: depth + 1)
        }
        return none
    }

    private static func expression(of item: CodeBlockItemSyntax) -> ExprSyntax? {
        if let expression = item.item.as(ExprSyntax.self) { return expression }
        return item.item.as(ExpressionStmtSyntax.self)?.expression
    }

    private static func adding(_ left: [Count], _ right: [Count]) -> [Count] { zip(left, right).map(+) }
    package static func larger(_ left: [Count], _ right: [Count]) -> [Count] { zip(left, right).map(Count.larger) }
}
