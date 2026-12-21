import GermanProtocolTypes
import Foundation
@testable import SwiftTLACompiler
@testable import SwiftTLA
import Testing

func renderedStateExpression(
  _ expression: StateExpr,
  variables: [String] = ["x", "a", "b"],
  strings: [String] = ["s"]
) throws -> String {
  // A second step compares the definition with itself, so the export writes it whatever its type.
  let rendered = StateExpr.operatorApplication(.reference("Rendered", arity: 0), [])
  return try TLASpec(
    name: "StateExpressionRendering",
    variables: variables.map { NamedVar(name: $0, initial: .int(0)) } + strings.map { NamedVar(name: $0, initial: .string("")) },
    actions: [NamedAction(name: "Tick", body: .guard_(.bool(true))),
              NamedAction(name: "UsesRendered", body: .guard_(.equal(rendered, rendered)))],
    invariants: [],
    formalOperatorDefinitions: [FormalOperatorDefinition(name: "Rendered", parameters: [], body: expression)]
  ).compile().productExport().tlaBundle.tla
}

func renderedActionExpression(_ expression: ActionExpr) throws -> String {
  try TLASpec(
    name: "ActionExpressionRendering",
    variables: [NamedVar(name: "x", initial: .int(0))],
    actions: [NamedAction(name: "Rendered", body: expression)],
    invariants: []
  ).compile().productExport().tlaBundle.tla
}

enum PartialFunctionKey: Int, CaseIterable, FiniteTLAValueDomain {
  case one = 1

  static let finiteValues: [Self] = [.one]
  static var defaultValue: Self { .one }
}

func compiledFixture<Model>(_ model: Model.Type, in path: String, relativeTo testFile: String = #filePath) throws -> CompiledModel {
    let source = URL(fileURLWithPath: testFile).deletingLastPathComponent().appendingPathComponent(path)
    return try CompiledModel(contentsOf: source, declarationNamed: String(describing: model),
        linked: TLAStandardLibrary.linked + [Node.self, CacheState.self, Command.self])
}

/// The compilation a model's generated machine was built from: the syntax parser's reading of
/// the model, not the runtime value of `Model.spec`.
func syntaxSpecification<Model>(_ model: Model.Type, in path: String, relativeTo testFile: String = #filePath) throws -> LoweredModule {
    try compiledFixture(model, in: path, relativeTo: testFile).specification
}

/// The specification the syntax parser read from a model: the value its generated machine was
/// compiled from.
func syntaxSource<Model>(_ model: Model.Type, in path: String, relativeTo testFile: String = #filePath) throws -> TLASpec {
    try compiledFixture(model, in: path, relativeTo: testFile).parsedSpecification
}
