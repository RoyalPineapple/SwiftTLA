import SwiftSyntax

/// The most one step of a model holding `@Owned` members says to its own holder, as a Swift expression that the
/// generated `_sends` evaluates. It counts as `LinkedSendCount` counts a step (as the gate counts its sends,
/// `Stmt.mostMessages`): statements in order add up, an `if` or a `switch` counts its largest arm, a `guard`'s `else`
/// leaves the step, a call of one of the model's own helpers counts the helper's body, and `outputs.x(...)` is one
/// message. A call of an owned member's action (`inner.ring()`, `ms[id]?.ring()`) says what the member's
/// `@Outputs(of:)` method says for each of the member's outputs inside the same step: the most the action says
/// (`_LinkedModel._mostSaid(byAction:)`) times the most the method says for one output. A member's count is the
/// member's own, which its macro wrote, so the count is an expression rather than a number.
package struct OwnedSaidCount {
    /// A count: a number, or what an owned member says, combined.
    indirect enum Count {
        case number(Int)
        case unbounded
        case sum([Count])
        case largest([Count])
        case times(Count, Count)
        /// The most the member's action says (`_LinkedModel._mostSaid(byAction:)`).
        case action(type: String, name: String)
        /// The most the member's turn `_turn` says (`_LinkedModel._sends(_:)`).
        case turn(type: String)

        var source: String {
            switch self {
            case .number(let count): String(count)
            case .unbounded: "SwiftTLA._unboundedSaid"
            case .sum(let counts): "SwiftTLA._saidSum(" + counts.map(\.source).joined(separator: ", ") + ")"
            case .largest(let counts): "SwiftTLA._saidLargest(" + counts.map(\.source).joined(separator: ", ") + ")"
            case .times(let left, let right): "SwiftTLA._saidTimes(\(left.source), \(right.source))"
            case .action(let type, let name): "SwiftTLA._ownedSaid(by: \(type).self, action: \(String(reflecting: name)))"
            case .turn(let type): "SwiftTLA._ownedTurnSaid(\(type).self, _turn)"
            }
        }

        static func adding(_ left: Count, _ right: Count) -> Count {
            switch (left, right) {
            case (.number(0), _): right
            case (_, .number(0)): left
            case (.number(let a), .number(let b)): .number(a + b)
            case (.sum(let a), .sum(let b)): .sum(a + b)
            case (.sum(let a), _): .sum(a + [right])
            default: .sum([left, right])
            }
        }

        static func larger(_ left: Count, _ right: Count) -> Count {
            switch (left, right) {
            case (.number(0), _): right
            case (_, .number(0)): left
            case (.number(let a), .number(let b)): .number(Swift.max(a, b))
            case (.largest(let a), _): .largest(a + [right])
            default: .largest([left, right])
            }
        }

        static func multiplying(_ left: Count, _ right: Count) -> Count {
            switch (left, right) {
            case (.number(0), _), (_, .number(0)): .number(0)
            case (.number(1), _): right
            case (_, .number(1)): left
            default: .times(left, right)
            }
        }
    }

    /// Each owned member by its handle: its model's type and its `@Outputs(of:)` method, if it has one.
    let members: [String: (type: String, handler: FunctionDeclSyntax?)]
    /// The model's own methods by name: the helpers a step may call.
    let helpers: [String: FunctionDeclSyntax]

    package init(members: [(handle: String, type: String, handler: FunctionDeclSyntax?)], in model: StructDeclSyntax) {
        self.members = Dictionary(members.map { ($0.handle, ($0.type, $0.handler)) }, uniquingKeysWith: { first, _ in first })
        var helpers: [String: FunctionDeclSyntax] = [:]
        for member in model.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) { helpers[function.name.text] = function }
        }
        self.helpers = helpers
    }

    /// The most the method `function` says, as a Swift expression.
    package func most(in function: FunctionDeclSyntax) -> String {
        var path = Path()
        return most(in: function, path: &path).source
    }

    /// The most a turn `_turn` of the member `handle` says through the member's `@Outputs(of:)` method, as a Swift
    /// expression.
    package func mostOfTurn(of handle: String) -> String {
        guard let member = members[handle], let handler = member.handler else { return "0" }
        var path = Path()
        return Count.multiplying(.turn(type: member.type), most(in: handler, path: &path)).source
    }

    private struct Path {
        var active: Set<SyntaxIdentifier> = []
        var repeated: Set<SyntaxIdentifier> = []
        var limits: [SyntaxIdentifier: Count] = [:]
    }

    /// First cut a loop of handlers and helpers at zero. If it can say anything, count again with an unbounded
    /// number of repetitions at the recursive call. Keep every action's multiplier: a member that says nothing until
    /// a later turn breaks the loop in this step. A loop with no output has zero to repeat.
    private func most(in method: FunctionDeclSyntax, path: inout Path) -> Count {
        guard path.active.insert(method.id).inserted else {
            if let limit = path.limits[method.id] { return limit }
            path.repeated.insert(method.id)
            return .number(0)
        }
        var count = most(in: method.body?.statements, path: &path)
        if path.repeated.remove(method.id) != nil {
            path.limits[method.id] = Count.multiplying(.unbounded, count)
            count = most(in: method.body?.statements, path: &path)
            path.limits.removeValue(forKey: method.id)
        }
        path.active.remove(method.id)
        return count
    }

    private func most(in statements: CodeBlockItemListSyntax?, path: inout Path) -> Count {
        var total = Count.number(0)
        for item in statements ?? [] {
            if item.item.is(GuardStmtSyntax.self) { continue }
            let counted: Count
            if let expression = Self.expression(of: item) {
                counted = most(in: expression, path: &path)
            } else if let variable = item.item.as(VariableDeclSyntax.self) {
                counted = variable.bindings.compactMap(\.initializer).map { most(in: $0.value, path: &path) }
                    .reduce(.number(0), Count.adding)
            } else {
                counted = .number(0)
            }
            total = Count.adding(total, counted)
        }
        return total
    }

    private func most(in expression: ExprSyntax, path: inout Path) -> Count {
        var expression = expression
        while true {
            if let attempt = expression.as(TryExprSyntax.self) { expression = attempt.expression; continue }
            if let wait = expression.as(AwaitExprSyntax.self) { expression = wait.expression; continue }
            if let chain = expression.as(OptionalChainingExprSyntax.self) { expression = chain.expression; continue }
            break
        }
        if let branch = expression.as(IfExprSyntax.self) {
            let otherwise: Count = switch branch.elseBody {
            case .ifExpr(let next): most(in: ExprSyntax(next), path: &path)
            case .codeBlock(let block): most(in: block.statements, path: &path)
            case nil: .number(0)
            }
            return Count.larger(most(in: branch.body.statements, path: &path), otherwise)
        }
        if let choice = expression.as(SwitchExprSyntax.self) {
            return choice.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
                .map { most(in: $0.statements, path: &path) }.reduce(.number(0), Count.larger)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return .number(0) }
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base {
            let name = access.declName.baseName.text
            if let target = base.as(DeclReferenceExprSyntax.self)?.baseName.text {
                if target == "outputs" { return .number(1) }
                if target == "self", let helper = helpers[name] {
                    return most(in: helper, path: &path)
                }
            }
            // A call of an owned member's action: `inner.ring()`, `self.inner.ring()`, `ms[id]?.ring()`.
            if let handle = Self.member(base), let member = members[handle], let handler = member.handler {
                return Count.multiplying(.action(type: member.type, name: name), most(in: handler, path: &path))
            }
            return .number(0)
        }
        if let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text, let helper = helpers[name] {
            return most(in: helper, path: &path)
        }
        return .number(0)
    }

    /// The handle of the member `base` names: the member itself, through `self`, or one of its copies by subscript.
    private static func member(_ base: ExprSyntax) -> String? {
        var base = base
        while true {
            if let chain = base.as(OptionalChainingExprSyntax.self) { base = chain.expression; continue }
            if let unwrap = base.as(ForceUnwrapExprSyntax.self) { base = unwrap.expression; continue }
            if let subscriptCall = base.as(SubscriptCallExprSyntax.self) { base = subscriptCall.calledExpression; continue }
            break
        }
        if let reference = base.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        if let access = base.as(MemberAccessExprSyntax.self), access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
            return access.declName.baseName.text
        }
        return nil
    }

    private static func expression(of item: CodeBlockItemSyntax) -> ExprSyntax? {
        if let expression = item.item.as(ExprSyntax.self) { return expression }
        return item.item.as(ExpressionStmtSyntax.self)?.expression
    }
}
