import UpstreamFormalModules
import Foundation
import SwiftTLACompilerSupport
import SwiftTLANativeCompiler
@testable import SwiftTLA
import Testing

func renderedStateExpression(
  _ expression: StateExpr,
  variables: [String] = ["x", "a", "b", "s"]
) throws -> String {
  try TLASpec(
    name: "StateExpressionRendering",
    variables: variables.map { NamedVar(name: $0, initial: .int(0)) },
    actions: [NamedAction(name: "Tick", body: .guard_(.bool(true)))],
    invariants: [],
    formalOperatorDefinitions: [FormalOperatorDefinition(name: "Rendered", parameters: [], body: expression)]
  ).compile().renderResolvedProgram().tlaBundle.tla
}

func renderedActionExpression(_ expression: ActionExpr) throws -> String {
  try TLASpec(
    name: "ActionExpressionRendering",
    variables: [NamedVar(name: "x", initial: .int(0))],
    actions: [NamedAction(name: "Rendered", body: expression)],
    invariants: []
  ).compile().renderResolvedProgram().tlaBundle.tla
}

enum PartialFunctionKey: Int, CaseIterable, FiniteTLAValueDomain {
  case one = 1

  static let finiteValues: [Self] = [.one]
  static var defaultValue: Self { .one }
}

func compiledFixture<Model>(_ model: Model.Type, in path: String, relativeTo testFile: String = #filePath) throws -> CompiledModel {
    let source = URL(fileURLWithPath: testFile).deletingLastPathComponent().appendingPathComponent(path)
    return try CompiledModel(contentsOf: source, declarationNamed: String(describing: model), modules: UpstreamFormalModules.providers)
}

/// The compilation a model's generated machine was built from: the syntax parser's reading of
/// the model, not the runtime value of `Model.spec`.
func syntaxSpecification<Model>(_ model: Model.Type, in path: String, relativeTo testFile: String = #filePath) throws -> CompiledSpecification {
    try compiledFixture(model, in: path, relativeTo: testFile).specification
}

/// The specification the syntax parser read from a model: the value its generated machine was
/// compiled from.
func syntaxSource<Model>(_ model: Model.Type, in path: String, relativeTo testFile: String = #filePath) throws -> TLASpec {
    try compiledFixture(model, in: path, relativeTo: testFile).parsedSpecification
}

extension CompiledSpecification {
    /// Renders a runtime-built specification through the resolved program, as `CompiledModel` does.
    func renderResolvedProgram() throws -> RenderedSpecification {
        try CompiledProgram(inputs: SourceTypeResolver().resolve(in: self)).render(validation: nil)
    }
}
