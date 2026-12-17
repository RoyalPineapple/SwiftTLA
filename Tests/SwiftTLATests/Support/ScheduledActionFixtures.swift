@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// One model with integer fields that start at zero and the given independent steps.
func scheduledModel(fields: [String], steps: [AtomicStep]) -> TLASpec {
    var model = TLASpec(name: "ScheduledActions", variables: fields.map { .init(name: $0, initial: .int(0)) },
        actions: [], invariants: [])
    model.sourceAtomicSteps = steps
    return model
}

func scheduledStep(_ name: String, bindings: [ActionBinding] = [], _ statements: [AlgorithmStatementModel]) -> AtomicStep {
    .init(model: .init(label: .init(name: name), statements: statements), bindings: bindings)
}

func assigning(_ field: String, _ value: StateExpr) -> AlgorithmStatementModel {
    .set(target: .root(field), value: value)
}

/// Both alternatives write x and then copy it to y. Their two x binders have the same type and differ only in scope.
var alternativeReads: TLASpec {
    scheduledModel(fields: ["x", "y"], steps: [scheduledStep("pick", [
        .either([assigning("x", .int(1)), assigning("y", .variable("x"))], [assigning("x", .int(2)), assigning("y", .variable("x"))])
    ])])
}

/// The second alternative's copied read, and that same read pointed at the first alternative's binder.
func siblingScopeRead(in behavior: CompiledBehavior) throws -> (original: IRExpr, foreign: IRExpr) {
    let action = try #require(behavior.actions.first)
    var reads: [IRExpr] = []
    _ = action.body.traverse(scope: .init(.action(action.id)), mode: .read, observe: { _, _ in }) { expression, _, role in
        if case .value = role, case .boundValue = expression.operation { reads.append(expression) }
        return expression
    }
    try #require(reads.count == 2 && reads[0].operation != reads[1].operation)
    return (reads[1], .init(operation: reads[0].operation, resultType: reads[1].resultType, children: []))
}

extension CompiledBehavior {
    func replacing(_ original: IRExpr, with replacement: IRExpr) -> Self {
        map { $0.hasSameOccurrence(as: original) ? replacement : $0 }
    }
}
