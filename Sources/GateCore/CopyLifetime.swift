import SwiftSyntax
import SwiftTLACheckedModel

/// Removing or replacing a copy, at any depth, retires its outstanding calls and starts the next copy fresh, natively
/// and in the export. The gate refuses the copy writes for which it cannot show this from the source.
enum CopyLifetime {
    /// What the path to an owned copy write `name[key] = Model()` shows about the id.
    enum Before: Equatable {
        /// An `if`, `guard` or `#when` on the path requires `name[key] == nil`, and nothing between it and the write
        /// assigns `name` or the key's variable.
        case free
        /// The path may remove a copy first. Two ids can name one copy, so removing any of them counts.
        case removed
        /// The write is in a helper, whose callers the gate does not follow.
        case helper
        case unknown
    }

    /// The copy `collection[key]`, as the write names it.
    struct Target {
        let collection: String
        let key: String
        /// The variable the key is read from: `slot` in `workers[slot]`.
        let root: String?

        init(collection: String, key: ExprSyntax) {
            self.collection = collection
            self.key = CopyLifetime.squeezed(key.trimmedDescription)
            root = CopyLifetime.root(of: key)
        }

        /// Whether `expression` is `collection[key]` or `self.collection[key]`.
        func matches(_ expression: ExprSyntax) -> Bool {
            guard let keyed = CopyLifetime.unwrapped(expression).as(SubscriptCallExprSyntax.self),
                  CopyLifetime.root(of: keyed.calledExpression) == collection,
                  keyed.calledExpression.as(DeclReferenceExprSyntax.self) != nil
                    || keyed.calledExpression.as(MemberAccessExprSyntax.self)?.base?.as(DeclReferenceExprSyntax.self)?
                        .baseName.tokenKind == .keyword(.self),
                  keyed.arguments.count == 1, let only = keyed.arguments.first, only.label == nil
            else { return false }
            return CopyLifetime.squeezed(only.expression.trimmedDescription) == key
        }
    }

    /// Walks from `write` to the start of its function: the statements before it on its path, the nearest first, and
    /// the conditions of the `if`s around it.
    static func before(_ write: some SyntaxProtocol, target: Target) -> Before {
        var current = Syntax(write)
        var free = false
        while let parent = current.parent {
            if let function = parent.as(FunctionDeclSyntax.self) {
                let entries: Set<String> = [Vocabulary.action, Vocabulary.step, Vocabulary.outputs]
                let entry = function.attributes.contains {
                    $0.as(AttributeSyntax.self).map { entries.contains($0.attributeName.trimmedDescription) } ?? false
                }
                guard entry else { return .helper }
                break
            }
            if parent.is(ClosureExprSyntax.self) { return .unknown }
            if let list = parent.as(CodeBlockItemListSyntax.self) {
                for item in list.prefix(while: { $0.id != current.id }).reversed() {
                    if removes(Syntax(item), from: target.collection) { return .removed }
                    if free { continue }
                    if assigns(item, target) { return .unknown }
                    if let condition = required(item), requiresAbsence(condition, target) { free = true }
                    if let check = item.item.as(GuardStmtSyntax.self), requiresAbsence(check.conditions, target) { free = true }
                }
            }
            if !free, let branch = parent.as(IfExprSyntax.self), branch.body.id == current.id,
               requiresAbsence(branch.conditions, target) {
                free = true
            }
            current = parent
        }
        return free ? .free : .unknown
    }

    /// The native and formal constraint both intersect the endpoints' keys. Check the
    /// composed action too: two separately safe child calls can retire and reinsert
    /// the same key. No receiver is constructed to establish this proof.
    static func checkedPairs(_ roles: [Held], in member: Member) throws(Refusal) -> Set<[Int]> {
        var paired: Set<[Int]> = []
        for slot in roles {
            let field = slot.field.index
            if slot.copies != nil, slot.member.comparesEndpoints { paired.insert([field]) }
            for path in slot.member.pairedCopies { paired.insert([field] + path) }
        }
        guard !paired.isEmpty else { return [] }
        for action in member.model.actions {
            var removed: Set<[Int]> = []
            try validate(action.body, paired: paired, removed: &removed)
        }
        // A carried field becomes a record position when the enclosing model takes it.
        return Set(paired.compactMap { path in
            member.positions[path[0]].map { [$0] + path.dropFirst() }
        })
    }

    private static func validate(_ body: [Stmt], paired: Set<[Int]>, removed: inout Set<[Int]>) throws(Refusal) {
        for statement in body {
            switch statement {
            case .assign(let field, let value, let at):
                var path = [field.index]
                var write = value
                // Carrying a write wraps it with a record update for each owner
                // and a dictionary update when that owner is itself a copy.
                contents: while true {
                    switch write.kind {
                    case .recordWith(_, let position, let nested):
                        path.append(position)
                        write = nested
                    case .apply(.dictRemoving, _):
                        if paired.contains(path) { removed.insert(path) }
                        break contents
                    case .apply(.dictSetting, let parts):
                        write = parts[2]
                        if case .record = write.kind, removed.contains(path) {
                            throw Refusal(message: "A transition constraint cannot compare a retired copy with its replacement. "
                                + "Make the new copy in a later step.", span: at)
                        }
                    default: break contents
                    }
                }
            case .branch(_, let yes, let no, _):
                var alternative = removed
                try validate(yes, paired: paired, removed: &removed)
                try validate(no, paired: paired, removed: &alternative)
                removed.formUnion(alternative)
            default: break
            }
        }
    }

    /// The condition of `try #when(condition)`.
    private static func required(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        let expression = item.item.as(ExprSyntax.self)
        let macro = expression?.as(TryExprSyntax.self)?.expression.as(MacroExpansionExprSyntax.self)
            ?? expression?.as(MacroExpansionExprSyntax.self)
        guard let macro, macro.macroName.text == Vocabulary.when else { return nil }
        return Gate.whenCondition(macro)
    }

    private static func requiresAbsence(_ conditions: ConditionElementListSyntax, _ target: Target) -> Bool {
        conditions.contains { $0.condition.as(ExprSyntax.self).map { requiresAbsence($0, target) } ?? false }
    }

    /// Whether `condition` holds only when the target is `nil`: it says so itself, or through either side of `&&`.
    private static func requiresAbsence(_ condition: ExprSyntax, _ target: Target) -> Bool {
        let condition = unwrapped(condition)
        guard let infix = condition.as(InfixOperatorExprSyntax.self),
              let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text else { return false }
        switch operation {
        case "&&":
            return requiresAbsence(infix.leftOperand, target) || requiresAbsence(infix.rightOperand, target)
        case "==":
            return unwrapped(infix.rightOperand).is(NilLiteralExprSyntax.self) && target.matches(infix.leftOperand)
                || unwrapped(infix.leftOperand).is(NilLiteralExprSyntax.self) && target.matches(infix.rightOperand)
        default:
            return false
        }
    }

    /// Whether `node` takes a copy out of `collection`, itself or through a method of the model it calls. The subset
    /// removes an owned copy only by setting its entry to `nil`.
    private static func removes(_ node: Syntax, from collection: String, following: Set<SyntaxIdentifier> = []) -> Bool {
        let writes = Writes(viewMode: .sourceAccurate)
        writes.walk(node)
        if writes.assignments.contains(where: {
            root(of: $0.leftOperand) == collection && unwrapped($0.rightOperand).is(NilLiteralExprSyntax.self)
        }) { return true }
        return writes.calls.contains { call in
            if callsCopy(call, in: collection) {
                return handlers(of: collection, around: node).contains { handler in
                    guard let body = handler.body, !following.contains(handler.id) else { return false }
                    return removes(Syntax(body), from: collection, following: following.union([handler.id]))
                }
            }
            guard let name = method(calledBy: call) else { return false }
            return methods(named: name, around: node).contains { method in
                guard let body = method.body, !following.contains(method.id) else { return false }
                return removes(Syntax(body), from: collection, following: following.union([method.id]))
            }
        }
    }

    /// The methods called `name` that are declared in the model around `node`.
    private static func methods(named name: String, around node: Syntax) -> [FunctionDeclSyntax] {
        functions(around: node).filter { $0.name.text == name }
    }

    /// The `@Outputs(of: \Self.collection)` handlers of the model around `node`. A copy's output reaches its handler
    /// in the step of the call that said it.
    private static func handlers(of collection: String, around node: Syntax) -> [FunctionDeclSyntax] {
        functions(around: node).filter { function in
            function.attributes.contains { element in
                guard let attribute = element.as(AttributeSyntax.self),
                      attribute.attributeName.trimmedDescription == Vocabulary.outputs,
                      case let .argumentList(arguments) = attribute.arguments else { return false }
                return arguments.contains { squeezed($0.expression.trimmedDescription) == "\\Self.\(collection)" }
            }
        }
    }

    private static func functions(around node: Syntax) -> [FunctionDeclSyntax] {
        var current = node
        while let parent = current.parent {
            if let members = parent.as(MemberBlockItemListSyntax.self) {
                return members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            }
            current = parent
        }
        return []
    }

    /// Whether `call` runs an action of a copy in `collection`: `workers[id]?.stop()`.
    private static func callsCopy(_ call: FunctionCallExprSyntax, in collection: String) -> Bool {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base else { return false }
        return root(of: base) == collection
    }

    /// The method of the model `call` runs: `clear` in `clear(id)` or `self.clear(id)`.
    private static func method(calledBy call: FunctionCallExprSyntax) -> String? {
        if let name = call.calledExpression.as(DeclReferenceExprSyntax.self) { return name.baseName.text }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return nil }
        return member.declName.baseName.text
    }

    /// Whether `item` assigns the collection or the key's variable, by `=` or a compound assignment.
    private static func assigns(_ item: CodeBlockItemSyntax, _ target: Target) -> Bool {
        assignments(in: item).contains { assignment in
            let written = root(of: assignment.leftOperand)
            return written == target.collection || written != nil && written == target.root
        }
    }

    private static func assignments(in item: CodeBlockItemSyntax) -> [InfixOperatorExprSyntax] {
        let writes = Writes(viewMode: .sourceAccurate)
        writes.walk(item)
        return writes.assignments
    }

    /// The assignments and calls in a piece of a body.
    private final class Writes: SyntaxVisitor {
        var assignments: [InfixOperatorExprSyntax] = []
        var calls: [FunctionCallExprSyntax] = []

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            calls.append(node)
            return .visitChildren
        }

        override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            if node.operator.is(AssignmentExprSyntax.self) {
                assignments.append(node)
            } else if let operation = node.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
                      operation.count > 1, operation.hasSuffix("="),
                      !["==", "!=", "<=", ">=", "==="].contains(operation) {
                assignments.append(node)
            }
            return .visitChildren
        }
    }

    /// The variable an expression starts from: `slot` in `slot`, `self.slot`, `slot.number` or `workers[slot]`.
    fileprivate static func root(of expression: ExprSyntax) -> String? {
        let expression = unwrapped(expression)
        if let name = expression.as(DeclReferenceExprSyntax.self) {
            return name.baseName.tokenKind == .keyword(.self) ? nil : name.baseName.text
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            if let base = member.base?.as(DeclReferenceExprSyntax.self), base.baseName.tokenKind == .keyword(.self) {
                return member.declName.baseName.text
            }
            return member.base.flatMap { root(of: $0) }
        }
        if let keyed = expression.as(SubscriptCallExprSyntax.self) { return root(of: keyed.calledExpression) }
        if let chained = expression.as(OptionalChainingExprSyntax.self) { return root(of: chained.expression) }
        if let forced = expression.as(ForceUnwrapExprSyntax.self) { return root(of: forced.expression) }
        return nil
    }

    /// `expression` without the parentheses around it.
    fileprivate static func unwrapped(_ expression: ExprSyntax) -> ExprSyntax {
        guard let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
              only.label == nil else { return expression }
        return unwrapped(only.expression)
    }

    fileprivate static func squeezed(_ text: String) -> String { text.filter { !$0.isWhitespace } }
}
