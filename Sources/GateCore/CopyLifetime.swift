import SwiftSyntax

/// Removing or replacing a copy, at any depth, retires its outstanding calls and starts the next copy fresh, natively
/// and in the export. The gate refuses the copy writes for which it cannot show this from the source.
enum CopyLifetime {
    /// What the path to an owned copy write `name[key] = Model()` shows about the id.
    enum Before: Equatable {
        /// A `#when` or `if` condition on the path requires `name[key] == nil`, and nothing on the path writes it since.
        case free
        /// The path may remove the copy first.
        case removed
        case unknown
    }

    /// The statements before `write` on its path, the nearest first, and the conditions of the `if`s around it.
    static func before(_ write: some SyntaxProtocol, target: String) -> Before {
        let wanted = squeezed(target)
        var current = Syntax(write)
        var free = false
        while let parent = current.parent, !parent.is(FunctionDeclSyntax.self), !parent.is(ClosureExprSyntax.self) {
            if let list = parent.as(CodeBlockItemListSyntax.self) {
                for item in list.prefix(while: { $0.id != current.id }).reversed() {
                    if writes(item, wanted, removing: true) { return .removed }
                    if !free && writes(item, wanted, removing: false) { return .unknown }
                    if !free, let condition = required(item), requiresAbsence(condition, wanted) { free = true }
                }
            }
            if !free, let branch = parent.as(IfExprSyntax.self), branch.body.id == current.id,
               branch.conditions.contains(where: {
                   $0.condition.as(ExprSyntax.self).map { requiresAbsence($0, wanted) } ?? false
               }) {
                free = true
            }
            current = parent
        }
        return free ? .free : .unknown
    }

    /// The condition of `try #when(condition)`.
    private static func required(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        let expression = item.item.as(ExprSyntax.self)
        let macro = expression?.as(TryExprSyntax.self)?.expression.as(MacroExpansionExprSyntax.self)
            ?? expression?.as(MacroExpansionExprSyntax.self)
        guard let macro, macro.macroName.text == Vocabulary.when, macro.arguments.count == 1 else { return nil }
        return macro.arguments.first?.expression
    }

    /// Whether `item` writes `target`: `target = nil` when `removing`, any other value when not.
    private static func writes(_ item: CodeBlockItemSyntax, _ target: String, removing: Bool) -> Bool {
        let finder = WriteFinder(target, removing: removing)
        finder.walk(item)
        return finder.found
    }

    private final class WriteFinder: SyntaxVisitor {
        let target: String
        let removing: Bool
        var found = false

        init(_ target: String, removing: Bool) {
            self.target = target
            self.removing = removing
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            if node.operator.is(AssignmentExprSyntax.self), CopyLifetime.squeezed(node.leftOperand.trimmedDescription) == target,
               node.rightOperand.is(NilLiteralExprSyntax.self) == removing {
                found = true
            }
            return .visitChildren
        }
    }

    /// Whether `condition` holds only when `target == nil`: it says so itself, or through either side of `&&`.
    private static func requiresAbsence(_ condition: ExprSyntax, _ target: String) -> Bool {
        if let tuple = condition.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
           only.label == nil {
            return requiresAbsence(only.expression, target)
        }
        guard let infix = condition.as(InfixOperatorExprSyntax.self),
              let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text else { return false }
        switch operation {
        case "&&":
            return requiresAbsence(infix.leftOperand, target) || requiresAbsence(infix.rightOperand, target)
        case "==":
            return infix.rightOperand.is(NilLiteralExprSyntax.self) && squeezed(infix.leftOperand.trimmedDescription) == target
                || infix.leftOperand.is(NilLiteralExprSyntax.self) && squeezed(infix.rightOperand.trimmedDescription) == target
        default:
            return false
        }
    }

    fileprivate static func squeezed(_ text: String) -> String { text.filter { !$0.isWhitespace } }
}
