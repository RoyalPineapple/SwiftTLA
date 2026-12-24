import SwiftSyntax

/// A count that may have no bound (a send in a loop or a closure, or a recursive call).
struct Count: Equatable {
    var value: Int?

    static let zero = Count(value: 0)
    static let unbounded = Count(value: nil)

    static func + (left: Count, right: Count) -> Count {
        guard let a = left.value, let b = right.value else { return .unbounded }
        return Count(value: a + b)
    }

    static func * (left: Count, right: Count) -> Count {
        if left.value == 0 || right.value == 0 { return .zero }
        guard let a = left.value, let b = right.value else { return .unbounded }
        return Count(value: a * b)
    }

    func max(_ other: Count) -> Count {
        guard let a = value, let b = other.value else { return .unbounded }
        return Count(value: Swift.max(a, b))
    }
}

/// What one piece of code does in one step: messages put into the wall's inbox, and outputs said by its own model.
struct Cost: Equatable {
    var sends: Count
    var outs: Count

    static let zero = Cost(sends: .zero, outs: .zero)

    static func + (left: Cost, right: Cost) -> Cost {
        Cost(sends: left.sends + right.sends, outs: left.outs + right.outs)
    }

    func max(_ other: Cost) -> Cost {
        Cost(sends: sends.max(other.sends), outs: outs.max(other.outs))
    }

    var isZero: Bool { self == .zero }
}

/// R6: the most messages `H` (with every model it owns, at any depth) puts into `M`'s inbox in one step, read from
/// its code. A step is one action of `H`, one process step or process turn, or one delivery from a linked member's
/// outbox, anywhere in `H`'s owned tree. An owned member's action counts its own sends, plus, for each output it says,
/// what its holder's handler for that member does (the handler runs in the same step). Branches count their larger
/// side; a send in a loop or a closure, or a recursive call, has no bound and the wall is refused.
struct SendBound {
    /// A model in `H`'s owned tree, the names under which it reaches the wall (`$kitchen`), and its holder.
    final class Context {
        let model: Model
        let roles: Set<String>
        let holder: Context?
        let memberName: String?

        init(model: Model, roles: Set<String>, holder: Context?, memberName: String?) {
            self.model = model
            self.roles = roles
            self.holder = holder
            self.memberName = memberName
        }
    }

    let byName: [String: Model]
    let holder: Model
    let wall: String

    /// The bound and the step that reaches it (`Counter.order`), or why there is none.
    func most() throws(WallRefusal) -> (count: Int, step: String?) {
        var contexts: [Context] = []
        var work = [Context(model: holder, roles: [wall], holder: nil, memberName: nil)]
        while let context = work.popLast() {
            contexts.append(context)
            for name in context.model.memberOrder {
                guard let member = context.model.members[name] else { continue }
                let passed = passedRoles(member, from: context)
                if member.kind == .linked {
                    if !passed.isEmpty {
                        throw WallRefusal(message: "\(context.model.file.site(member.decl)): the linked member `\(name)` "
                            + "is given the wall's role and can send into it too: two senders into one inbox (A2)")
                    }
                    continue
                }
                guard let typeName = member.typeName, let model = byName[typeName] else { continue }
                work.append(Context(model: model, roles: passed, holder: context, memberName: name))
            }
        }
        var best = 0
        var bestStep: String?
        for context in contexts {
            for (name, function) in context.model.methods.sorted(by: { $0.key < $1.key }) {
                let role = context.model.methodRoles[name]
                let isEntry: Bool
                switch role {
                case .step?, .process?: isEntry = true
                case .action?: isEntry = context.holder == nil
                case .handler(let member)?: isEntry = context.model.members[member]?.kind == .linked
                default: isEntry = false
                }
                guard isEntry else { continue }
                var visiting: Set<String> = []
                var cost = methodCost(function, in: context, visiting: &visiting)
                var level = context
                while let up = level.holder, let member = level.memberName {
                    let handler = handlerCost(member, in: up)
                    cost = Cost(sends: cost.sends + cost.outs * handler.sends, outs: cost.outs * handler.outs)
                    level = up
                }
                guard let sends = cost.sends.value else {
                    throw WallRefusal(message: "\(context.model.file.site(function.name)): cannot bound how many messages "
                        + "`\(context.model.name).\(name)` sends to `\(wall)` in one step (a send in a loop, a closure or a "
                        + "recursive call), so the environment cannot cover its batches (R6)")
                }
                if sends > best {
                    best = sends
                    bestStep = "\(context.model.name).\(name) at \(context.model.file.site(function.name))"
                }
            }
        }
        return (best, bestStep)
    }

    /// The labels of an owned member's initializer that pass one of the wall's roles: `Counter(kitchen: \Self.$kitchen)`.
    private func passedRoles(_ member: Member, from context: Context) -> Set<String> {
        guard let call = member.initializer?.as(FunctionCallExprSyntax.self) else { return [] }
        var result: Set<String> = []
        for argument in call.arguments {
            guard let path = argument.expression.as(KeyPathExprSyntax.self),
                  let last = path.components.last?.component.as(KeyPathPropertyComponentSyntax.self)?.declName.baseName.text,
                  last.hasPrefix("$"), context.roles.contains(String(last.dropFirst())) else { continue }
            if let label = argument.label?.text { result.insert(label) }
        }
        return result
    }

    private func handlerCost(_ member: String, in context: Context) -> Cost {
        guard let handler = context.model.handlers[member] else { return .zero }
        var visiting: Set<String> = []
        return methodCost(handler, in: context, visiting: &visiting)
    }

    private func methodCost(_ function: FunctionDeclSyntax, in context: Context, visiting: inout Set<String>) -> Cost {
        let key = context.model.name + "." + function.name.text
        guard visiting.insert(key).inserted else { return Cost(sends: .unbounded, outs: .unbounded) }
        defer { visiting.remove(key) }
        guard let body = function.body else { return .zero }
        return cost(Syntax(body), in: context, visiting: &visiting)
    }

    private func cost(_ node: Syntax, in context: Context, visiting: inout Set<String>) -> Cost {
        if let ifExpr = node.as(IfExprSyntax.self) {
            let condition = cost(Syntax(ifExpr.conditions), in: context, visiting: &visiting)
            let body = cost(Syntax(ifExpr.body), in: context, visiting: &visiting)
            let other = ifExpr.elseBody.map { cost(Syntax($0), in: context, visiting: &visiting) } ?? .zero
            return condition + body.max(other)
        }
        if let switchExpr = node.as(SwitchExprSyntax.self) {
            var most = Cost.zero
            for element in switchExpr.cases {
                most = most.max(cost(Syntax(element), in: context, visiting: &visiting))
            }
            return cost(Syntax(switchExpr.subject), in: context, visiting: &visiting) + most
        }
        if node.is(ForStmtSyntax.self) || node.is(WhileStmtSyntax.self) || node.is(RepeatStmtSyntax.self)
            || node.is(ClosureExprSyntax.self) {
            let inside = children(node, in: context, visiting: &visiting)
            return Cost(sends: inside.sends.value == 0 ? .zero : .unbounded, outs: inside.outs.value == 0 ? .zero : .unbounded)
        }
        var result = children(node, in: context, visiting: &visiting)
        if let call = node.as(FunctionCallExprSyntax.self) {
            result = result + callCost(call, in: context, visiting: &visiting)
        }
        return result
    }

    private func children(_ node: Syntax, in context: Context, visiting: inout Set<String>) -> Cost {
        var result = Cost.zero
        for child in node.children(viewMode: .sourceAccurate) {
            result = result + cost(child, in: context, visiting: &visiting)
        }
        return result
    }

    private func callCost(_ call: FunctionCallExprSyntax, in context: Context, visiting: inout Set<String>) -> Cost {
        let model = context.model
        if let callee = call.calledExpression.as(MemberAccessExprSyntax.self), let base = callee.base {
            if base.isOutputs { return Cost(sends: .zero, outs: Count(value: 1)) }
            if let role = base.as(DeclReferenceExprSyntax.self)?.baseName.text, role.hasPrefix("$") {
                return context.roles.contains(String(role.dropFirst())) ? Cost(sends: Count(value: 1), outs: .zero) : .zero
            }
            // A typed request through the bound role (`try await stock.reserve()`) is a message into the inbox too.
            if let name = base.as(DeclReferenceExprSyntax.self)?.baseName.text, context.roles.contains(name),
               model.members[name]?.kind == .linked {
                return Cost(sends: Count(value: 1), outs: .zero)
            }
            if let name = base.as(DeclReferenceExprSyntax.self)?.baseName.text, let member = model.members[name],
               member.kind == .owned, let typeName = member.typeName, let inner = byName[typeName],
               let function = inner.methods[callee.declName.baseName.text] {
                let child = Context(model: inner, roles: passedRoles(member, from: context), holder: context, memberName: name)
                let called = methodCost(function, in: child, visiting: &visiting)
                var handlerVisiting = visiting
                let handler = model.handlers[name].map { methodCost($0, in: context, visiting: &handlerVisiting) } ?? .zero
                return Cost(sends: called.sends + called.outs * handler.sends, outs: called.outs * handler.outs)
            }
        }
        // A step awaited by a process is a step of its own, counted on its own.
        if let name = call.modelMethodName, let function = model.methods[name], model.methodRoles[name] != .step {
            return methodCost(function, in: context, visiting: &visiting)
        }
        return .zero
    }
}
