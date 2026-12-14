@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

extension DeclTable {
  func testVariableID(named name: String) -> VariableID? {
    variables.first { $0.declaration.name == name }?.id
  }

  func testActionID(named name: String) -> ActionID? {
    actions.first { $0.declaration.name == name }?.id
  }
}

func compiledValue(
  _ expression: StateExpr,
  values: [(String, TLAValue)] = [],
  recursiveFunctions: [RecursiveFunc] = [],
  formalOperators: [FormalOperatorDefinition] = []
) throws -> TLAValue {
  let variables = values.sorted { $0.0 < $1.0 }.map { name, value in
    NamedVar(
      name: name,
      initialization: .value(value),
      origin: .compiler
    )
  }
  let resultName = "result"
  let specification = TLASpec(
    name: "CompiledExpressionTest",
    variables: variables + [NamedVar(
      name: resultName,
      initialization: .expression(expression),
      origin: .compiler
    )],
    actions: [],
    invariants: [],
    recursiveFuncs: recursiveFunctions,
    formalOperatorDefinitions: formalOperators
  )
  let compilation = try specification.compile()
  var values: [VariableID: CompiledValue] = [:]
  for (variable, initialization) in compilation.semantics.behavior.initializations {
    guard case .value(let initializer) = initialization else {
      throw CompiledEvaluationError.uninitializedVariable(variable)
    }
    values[variable] = try IREvaluator(variableValues: values, operators: compilation.semantics.operators)
      .evaluate(initializer)
  }
  let resultVariableID = try #require(compilation.layout.testVariableID(named: resultName))
  return try #require(values[resultVariableID]).rendered(using: compilation.layout)
}

func projection(_ values: [(String, TLAValue)]) throws -> TLAStateProjection {
  try .init(validating: try values.map { name, value in
    .init(token: try #require(TLAStateProjection.Token(validating: name)), value: value)
  })
}

func value(_ name: String, in projection: TLAStateProjection) throws -> TLAValue? {
  try projection.value(for: #require(TLAStateProjection.Token(validating: name)))
}
