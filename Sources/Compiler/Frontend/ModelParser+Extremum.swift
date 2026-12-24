import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// `xs.min()!` or `xs.max()!` in a model body, where `xs` is a `Set<Int>`, an `[Int]` or a range of Ints. It reads as
    /// the CHOOSE that `#choose(from: xs) { x in xs.allSatisfy { x <= $0 } }` reads as (`>=` for `max`), so the export and
    /// the checked values are the same for both spellings. An array gives the set of its elements, as `Set(xs)` does.
    ///
    /// On an empty collection Swift stops at the `!`, and CHOOSE has no member to pick, as for `#choose`.
    ///
    /// nil tries the next form; `.some(nil)` refuses the expression, and a refusal the author can fix records
    /// `extremumDiagnostic`. `min()` without `!` is an Optional, which a model value cannot be.
    func decodeExtremum(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr?? {
        guard decodesHelperBody else { return .none }
        if let optional = optionalExtremum(expression, scope: scope) {
            extremumDiagnostic = extremumDiagnostic ?? optional
            return .some(nil)
        }
        guard let found = extremumCall(expression),
              let type = extremumReceiverType(found.receiver, scope: scope, untyped: .set(.int)) else { return .none }
        guard type.selectedElement == .int else {
            extremumDiagnostic = extremumDiagnostic ?? SourceParseDiagnostic(
                message: "`\(found.name)()` reads a collection of Ints only: a model compares only Ints with `<=`.",
                source: found.call,
                expected: "\(found.receiver.trimmedDescription).\(found.name)()! on a Set<Int>, an [Int] or a range",
                nextSafeAction: "Pick the member with `#choose(from:) { test }` and spell the order in the test.")
            return .some(nil)
        }
        guard let receiver = decodeTypedFacadeValue(found.receiver, scope: scope) else { return .some(nil) }
        // Each read of an array's elements has its own index, as each `Set(xs)` of the `#choose` spelling has.
        func members(index ordinal: Int) -> StateExpr {
            guard case .array = type else { return receiver }
            let index = scope.binderName(for: "$\(ordinal)", in: found.call, ordinal: ordinal)
            return .setMap(.tupleDynamicAccess(receiver, .variable(index)), index, .domain(receiver))
        }
        let chosen = scope.binderName(for: "$0", in: found.call, ordinal: 0)
        let other = scope.binderName(for: "$1", in: found.call, ordinal: 1)
        let ordered: StateExpr = found.name == "min"
            ? .lessOrEqual(.variable(chosen), .variable(other))
            : .greaterOrEqual(.variable(chosen), .variable(other))
        return .choose(members(index: 2), chosen, .forAll(members(index: 3), other, ordered))
    }

    /// `min(a, b)`, `max(a, b)` and `abs(a)` on Ints, the standard functions the gate's subset reads. Each reads as the
    /// IF the same Swift would be written as (`IF a <= b THEN a ELSE b` for `min`), so the export needs no operator of
    /// its own. The gate refuses a model that declares a function of one of these names, so the call is Swift's.
    ///
    /// nil tries the next form; `.some(nil)` refuses the expression.
    func decodeStandardIntFunction(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr?? {
        guard let call = unparenthesized(expression).as(FunctionCallExprSyntax.self),
              let reference = call.calledExpression.as(DeclReferenceExprSyntax.self), scope.operatorParameter(for: reference) == nil,
              case let name = reference.baseName.text, ["min", "max", "abs"].contains(name),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.allSatisfy({ $0.label == nil }), call.arguments.count == (name == "abs" ? 1 : 2)
        else { return .none }
        var values: [StateExpr] = []
        for argument in call.arguments {
            guard let value = decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: .int) else { return .some(nil) }
            values.append(value)
        }
        switch name {
        case "min": return .ifThenElse(.lessOrEqual(values[0], values[1]), values[0], values[1])
        case "max": return .ifThenElse(.greaterOrEqual(values[0], values[1]), values[0], values[1])
        default: return .ifThenElse(.lessThan(values[0], .value(.int(0))), .negate(values[0]), values[0])
        }
    }

    /// `xs.min()!` or `xs.max()!`: the receiver, the call and the member's name, read from the syntax alone.
    func extremumCall(_ expression: ExprSyntax) -> (receiver: ExprSyntax, call: FunctionCallExprSyntax, name: String)? {
        guard decodesHelperBody, let unwrap = unparenthesized(expression).as(ForceUnwrapExprSyntax.self),
              let call = unparenthesized(unwrap.expression).as(FunctionCallExprSyntax.self),
              let bare = bareExtremum(call) else { return nil }
        return (bare.receiver, call, bare.name)
    }

    /// The receiver's type when it is a Set, an Array or a range, the collections whose `min()` and `max()` the reader
    /// reads. Any other receiver the reader can type, such as a Dictionary or a type with its own `min()`, is left to
    /// the other forms. A receiver it cannot type gets `untyped`: `xs.min()!` reads it as a set, and the type checker
    /// then holds its members to Ints, as it does for `#choose`.
    func extremumReceiverType(_ receiver: ExprSyntax, scope: TypedFacadeScope,
                              untyped: CompiledValueType? = nil) -> CompiledValueType? {
        let type = typedFacadeValueType(receiver, scope: scope)
        switch type {
        case .set?, .array?: return type
        case nil: return untyped
        default: return nil
        }
    }

    /// `xs.min()` or `xs.max()`: no argument, no closure.
    private func bareExtremum(_ call: FunctionCallExprSyntax) -> (receiver: ExprSyntax, name: String)? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let receiver = member.base,
              ["min", "max"].contains(member.declName.baseName.text), member.declName.argumentNames == nil,
              call.arguments.isEmpty, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
        else { return nil }
        return (receiver, member.declName.baseName.text)
    }

    /// The error for `xs.min()` read as a value, alone or before `??`: the Optional itself, which a model cannot hold.
    private func optionalExtremum(_ expression: ExprSyntax, scope: TypedFacadeScope) -> SourceParseDiagnostic? {
        let expression = unparenthesized(expression)
        var candidate = expression
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "??" {
            candidate = unparenthesized(infix.leftOperand)
        } else if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count >= 3,
                  let first = sequence.elements.first,
                  sequence.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator.text == "??" {
            candidate = unparenthesized(first)
        }
        guard let call = candidate.as(FunctionCallExprSyntax.self), let bare = bareExtremum(call),
              extremumReceiverType(bare.receiver, scope: scope) != nil else { return nil }
        let accepted = "\(bare.receiver.trimmedDescription).\(bare.name)()!"
        return SourceParseDiagnostic(
            message: "`\(bare.name)()` gives an Optional, which a model value cannot be. Write `\(accepted)`.",
            source: call,
            expected: accepted,
            nextSafeAction: "Add `!`. Swift stops on an empty collection, as CHOOSE has no member to pick there; "
                + "test `isEmpty` first when the collection can be empty.")
    }
}
