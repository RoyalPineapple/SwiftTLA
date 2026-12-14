import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

@Suite(.serialized) struct CompiledExpressionEvaluationTests {
  @Test("sequence-from-set evaluates correctly")
  func recursiveBuiltins() throws {
    let sequenceValue = try compiledValue(.sequenceFromSet(.value(.set([.int(3), .int(1), .int(2)]))))
    #expect(sequenceValue == .tuple([.int(1), .int(2), .int(3)]))
  }

  @Test("DefineRecursive DSL body evaluates with depth tracking")
  func recursiveDSLEval() throws {
    let body: StateExpr = .ifThenElse(
      .equal(.setLiteral([]), .variable("S")),
      .tupleLiteral([]),
      .tupleConcatenate(
        .tupleLiteral([.any(from: .variable("S"))]),
        .recursiveCall(
          "SfS",
          [
            .setDifference(
              .variable("S"),
              .setLiteral([.any(from: .variable("S"))])
            )
          ])
      )
    )
    let fn = RecursiveFunc(name: "SfS", params: ["S"], body: body)
    let recursiveValue = try compiledValue(
      .recursiveCall("SfS", [.value(.set([.int(3), .int(1), .int(2)]))]),
      recursiveFunctions: [fn]
    )
    guard case .tuple(let values) = recursiveValue else {
      #expect(Bool(false))
      return
    }
    #expect(Set(values) == Set([.int(1), .int(2), .int(3)]))
  }

  @Test("nonterminating recursive operators stop at the recursion-depth limit")
  func nonterminatingRecursiveOperator() throws {
    let function = RecursiveFunc(
      name: "Loop",
      params: ["value"],
      body: .recursiveCall("Loop", [.variable("value")])
    )

    #expect(throws: EvalError.recursionDepthExceeded(4_096)) {
      try compiledValue(
        .recursiveCall("Loop", [.value(0)]),
        recursiveFunctions: [function]
      )
    }
  }

  @Test("TLAValue.function Comparable ordering")
  func functionComparable() {
    let small = TLAValue.function([.int(1): "a"])
    let large = TLAValue.function([.int(1): "a", .int(2): "b"])
    #expect(small < large)
    #expect(!(large < small))
  }

  @Test("typed function reads and updates lower structurally")
  func rawFunctionASTConstruction() {
    let phases = Var<Function<FunctionProcess, FunctionPhase>>("phases")
    #expect(phases[.first].raw == .functionApply(.variable("phases"), .value("first")))
    #expect(
      phases.updating(.first, to: FunctionPhase.done).raw
        == .except(.variable("phases"), .value("first"), .value("done")))
  }
}

private enum FunctionProcess: String, CaseIterable, FiniteTLAValueDomain {
  case first
  case second

  static let finiteValues = allCases
  static let defaultValue = FunctionProcess.first
}

private enum FunctionPhase: String, CaseIterable, FiniteTLAValueDomain {
  case initial
  case done

  static let finiteValues = allCases
  static let defaultValue = FunctionPhase.initial
}
