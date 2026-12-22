import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The value of a closed expression: a one-invariant specification compiled and its invariant evaluated. A test
/// witness for expression semantics; the product folds closed values in the lowerer.
func evaluateClosed(_ expression: StateExpr) throws -> TLAValue {
    let compilation = try TLASpec(
        name: "ClosedExpression",
        variables: [],
        actions: [],
        invariants: [.init(name: "value", body: expression)]
    ).compile()
    guard let invariant = compilation.semantics.behavior.invariants.first else {
        throw CompiledEvaluationError.unresolvedOperator
    }
    let query = try #require(invariant.loweredQuery)
    let value = try IREvaluator(variableValues: [:], operators: compilation.semantics.operators)
        .evaluate(query.expression)
    return try value.rendered(using: compilation.layout)
}
