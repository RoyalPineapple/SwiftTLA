import SwiftSyntax
import SwiftTLACompilerSupport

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
    /// The model's own methods by name, each with its argument labels: the helpers a step may call. Two methods can
    /// share a name, such as an action `step()` and a helper `step(_:)`, so a call picks the one its labels match.
    let helpers: [String: [FunctionDeclSyntax]]
    /// Each owned member's type and the method that takes its outputs, by role.
    let owned: [String: (type: String, handler: FunctionDeclSyntax?)]
    /// Each owned member's links that the model gives it, by role: its own name for the link, and the model's link.
    let given: [String: [(label: String, target: String)]]

    package init(links: [String], owned: [String: (type: String, handler: FunctionDeclSyntax?)] = [:],
                 given: [String: [(label: String, target: String)]] = [:], in model: StructDeclSyntax) {
        self.links = links
        self.owned = owned
        self.given = given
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
    package func most(in function: FunctionDeclSyntax) -> [Count] {
        most(in: function.body?.statements, path: Path())
    }

    /// What the owned member `role` sends on the links the model gives it, in a step whose own count of sends on its
    /// link `label` is `sends(label)`: each on the model's link it is given.
    package func given(to role: String, _ sends: (String) -> String) -> [Count] {
        var counted = none
        for link in given[role] ?? [] {
            guard let port = links.firstIndex(of: link.target) else { continue }
            counted[port + 1] += .expression(sends(link.label))
        }
        return counted
    }

    /// What a call of the owned member `role`'s action `action` sends on the links the model gives it.
    func given(to role: String, type: String, action: String, arguments: Int) -> [Count] {
        given(to: role) { label in
            arguments == 0 ? "\(type)._sends(._action(.\(action)))[\(type)._linkPort(\(String(reflecting: label)))]"
                : "\(type)._linkMost(\(String(reflecting: label)))"
        }
    }

    /// What one output of an owned member makes: the count of the method that takes it, or nothing.
    package func most(ofOutputOf role: String) -> [Count] {
        most(ofOutputOf: role, path: Path())
    }

    /// Where a count is being taken: how many helpers deep, and the members whose outputs it is inside.
    struct Path {
        var depth = 0
        var roles: [String] = []
        var deeper: Self { Self(depth: depth + 1, roles: roles) }
    }

    /// A member whose `@Outputs(of:)` method calls back, through other members' methods, into the member itself can
    /// make outputs again for each output it takes: a port its loop says anything on has no bound, and is `unbounded`.
    private func most(ofOutputOf role: String, path: Path) -> [Count] {
        guard let handler = owned[role]?.handler, !path.roles.contains(role) else { return none }
        let counted = most(in: handler.body?.statements, path: Path(depth: path.depth + 1, roles: path.roles + [role]))
        guard reaches(from: role).contains(role) else { return counted }
        return counted.map { $0 == .known(0) ? $0 : .unbounded }
    }

    /// The members whose methods the `@Outputs(of:)` method of `role` calls, directly or through other members'
    /// `@Outputs(of:)` methods and the model's own helpers. Read from the names the methods use, so it may say more.
    private func reaches(from role: String) -> Set<String> {
        var found: Set<String> = []
        var methods = owned[role]?.handler.map { [$0] } ?? []
        var seen = Set(methods.map(\.name.text))
        while let method = methods.popLast() {
            guard let body = method.body else { continue }
            for token in body.tokens(viewMode: .sourceAccurate) {
                let name = token.text
                if let member = owned[name], found.insert(name).inserted, let handler = member.handler,
                   seen.insert(handler.name.text).inserted {
                    methods.append(handler)
                } else if let named = helpers[name], seen.insert(name).inserted {
                    methods.append(contentsOf: named)
                }
            }
        }
        return found
    }

    package var none: [Count] { Array(repeating: .known(0), count: links.count + 1) }

    /// A count of messages on one port: a number, or a Swift expression of the members' counts.
    package enum Count: CustomStringConvertible, Equatable {
        case known(Int)
        case expression(String)
        /// No fixed bound: a loop of members' outputs can say it again and again. A step can never reserve room for it.
        case unbounded

        package var description: String {
            switch self {
            case .known(let count): String(count)
            case .expression(let text): text
            // Room no mailbox has, small enough that a holder's count of it does not overflow; a step with it stops.
            case .unbounded: "SwiftTLA.LinkSlots.uncountable"
            }
        }

        package static func + (left: Self, right: Self) -> Self {
            switch (left, right) {
            case (.known(let left), .known(let right)): .known(left + right)
            case (.unbounded, _), (_, .unbounded): .unbounded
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
            case (.unbounded, _), (_, .unbounded): .unbounded
            case (.known(0), let other), (let other, .known(0)): other
            default: left == right ? left : .expression("Swift.max(\(left), \(right))")
            }
        }

        /// `self` taken `times` times.
        package func times(_ times: String) -> Self {
            switch self {
            case .known(0): .known(0)
            case .unbounded: .unbounded
            case .known(1): .expression(times)
            default: .expression("(\(times) * \(self))")
            }
        }
    }

    private func most(in statements: CodeBlockItemListSyntax?, path: Path) -> [Count] {
        var total = none
        for item in statements ?? [] {
            if item.item.is(GuardStmtSyntax.self) { continue }
            let counted: [Count]
            if let expression = Self.expression(of: item) {
                counted = most(in: expression, path: path)
            } else if let variable = item.item.as(VariableDeclSyntax.self) {
                counted = variable.bindings.compactMap(\.initializer).map { most(in: $0.value, path: path) }
                    .reduce(into: none) { $0 = Self.adding($0, $1) }
            } else {
                counted = none
            }
            total = Self.adding(total, counted)
        }
        return total
    }

    private func most(in expression: ExprSyntax, path: Path) -> [Count] {
        var expression = expression
        while true {
            if let attempt = expression.as(TryExprSyntax.self) { expression = attempt.expression; continue }
            if let wait = expression.as(AwaitExprSyntax.self) { expression = wait.expression; continue }
            break
        }
        if let branch = expression.as(IfExprSyntax.self) {
            let otherwise: [Count] = switch branch.elseBody {
            case .ifExpr(let next): most(in: ExprSyntax(next), path: path)
            case .codeBlock(let block): most(in: block.statements, path: path)
            case nil: none
            }
            return Self.larger(most(in: branch.body.statements, path: path), otherwise)
        }
        if let choice = expression.as(SwitchExprSyntax.self) {
            return choice.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
                .map { most(in: $0.statements, path: path) }.reduce(into: none) { $0 = Self.larger($0, $1) }
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return none }
        let labels = call.arguments.map { $0.label?.text ?? "" }
        // A send to one copy: `$ms[id]?.send(...)`.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "send",
           let keyed = access.base?.as(OptionalChainingExprSyntax.self)?.expression.as(SubscriptCallExprSyntax.self),
           let target = Self.target(keyed.calledExpression), target.hasPrefix("$"),
           let link = links.firstIndex(of: String(target.dropFirst())) {
            var counted = none
            counted[link + 1] = .known(1)
            return counted
        }
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base,
           let target = Self.target(base) {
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
            if target == "self", path.depth < 16,
               let helper = helper(access.declName.baseName.sourceIdentifierName, labels: labels) {
                return most(in: helper.body?.statements, path: path.deeper)
            }
            if let member = owned[target] {
                let action = access.declName.baseName.text
                let outputs = "\(member.type)._swiftTLAMostOutputs_\(action)"
                return Self.adding(most(ofOutputOf: target, path: path).map { $0.times(outputs) },
                                   given(to: target, type: member.type, action: action, arguments: call.arguments.count))
            }
            return none
        }
        // `self.m.ring()`: a call into the owned member `m`.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           let inner = access.base?.as(MemberAccessExprSyntax.self),
           inner.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
           let member = owned[inner.declName.baseName.text] {
            let role = inner.declName.baseName.text, action = access.declName.baseName.text
            let outputs = "\(member.type)._swiftTLAMostOutputs_\(action)"
            return Self.adding(most(ofOutputOf: role, path: path).map { $0.times(outputs) },
                               given(to: role, type: member.type, action: action, arguments: call.arguments.count))
        }
        if let name = call.calledExpression.as(DeclReferenceExprSyntax.self).map({ $0.baseName.sourceIdentifierName }),
           let helper = helper(name, labels: labels), path.depth < 16 {
            return most(in: helper.body?.statements, path: path.deeper)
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

    private static func adding(_ left: [Count], _ right: [Count]) -> [Count] { zip(left, right).map(+) }
    package static func larger(_ left: [Count], _ right: [Count]) -> [Count] { zip(left, right).map(Count.larger) }
}
