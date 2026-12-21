@testable import SwiftTLACompiler
import Testing
@testable import SwiftTLA

import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
@testable import UpstreamParity

private func call(_ name: String, _ arguments: StateExpr...) -> StateExpr {
  .operatorApplication(.reference(name, arity: arguments.count), arguments.map { .value($0) })
}

@Suite("Local TLA+ operators")
struct LocalOperatorTests {
  @Test("an unbounded recursive helper runs in the generated checker and exports as a recursive operator")
  func generatedUnboundedLocalRecursion() throws {
    let scenario = try #require(UnboundedLocalRecursionFixture.scenarios().first)
    #expect(try scenario.evaluateAssumptions().satisfied)
    let file = testSourceFile("LocalOperatorFixtures.swift")
    let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
    let rendered = try CheckedGraphSpecification(result: result, identity: .init(value: scenario.compilationIdentity),
      assumptions: scenario).tlaBundle.tla
    let declaration = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("RECURSIVE ") })
    let name = try #require(declaration.dropFirst("RECURSIVE ".count).split(separator: "(").first)
    #expect(rendered.contains("\(name)(number) =="))
    #expect(rendered.contains("\(name)(4) = 10"))
  }

  @Test("bounded calls evaluate the domain before the argument and validate membership before the body")
  func boundedCallFailureOrder() {
    let division = StateExpr.divide(.int(1), .int(0))
    let choice = StateExpr.choose(.setLiteral([]), "item", .value(.bool(true)))
    func call(domain: StateExpr, argument: StateExpr) -> StateExpr {
      .letIn([
        LocalOperator("Bounded", parameters: ["value"], domain: domain, body: division)
      ], .recursiveCall("Bounded", [argument]))
    }
    #expect(throws: EvalError.divisionByZero) {
      try compiledValue(call(domain: division, argument: choice))
    }
    #expect(throws: EvalError.divisionByZero) {
      try compiledValue(call(domain: .int(0), argument: division))
    }
    #expect(throws: EvalError.expected(.set, actual: [.integer(0)])) {
      try compiledValue(call(domain: .int(0), argument: .int(1)))
    }
    #expect(throws: EvalError.recursiveArgumentOutsideDomain) {
      try compiledValue(call(domain: .setLiteral([]), argument: .int(1)))
    }
  }

  @Test("bounded LET rejects arguments outside its declared domain")
  func boundedLocalRecursionRejectsOutOfDomainArgument() throws {
    let expression: StateExpr = .letIn([
      LocalOperator("OnlyZero", parameters: ["value"], domain: .setLiteral([.int(0)]), body: .variable("value"))
    ], .recursiveCall("OnlyZero", [.int(1)]))

    #expect(throws: EvalError.recursiveArgumentOutsideDomain) {
      try compiledValue(expression)
    }
  }

  @Test("bounded LET exports a short-circuit guard before an out-of-domain recursive call")
  func boundedLocalRecursionExportsShortCircuitGuard() throws {
    let expression: StateExpr = .letIn([
      LocalOperator(
        "SA",
        parameters: ["ballot"],
        domain: .integerRange(.int(0), .int(2)),
        body: .exists(
          .integerRange(.int(-1), .int(0)),
          "prior",
          .or(
            .equal(.variable("prior"), .int(-1)),
            .functionApply(.variable("SA"), .variable("prior"))
          )
        )
      )
    ], .functionApply(.variable("SA"), .int(0)))

    #expect(try compiledValue(expression) == .bool(true))
    let source = """
      @TLAModel struct Bounded {
        private(set) var x = 0
        var Rendered: Bool {
          func SA(_ ballot: Int) -> Bool {
            ballot == 0 ? true : (0...2).contains(ballot) && (-1...0).contains { prior in
              prior == -1 || SA(ballot - 1)
            }
          }
          return SA(1)
        }
        @Invariant var correct: Bool { Rendered }
      }
      """
    let rendered = try checkedModel(source: source, declaration: "Bounded").exported().tla
    #expect(rendered.contains(#"ballot \in 0..2 /\ (\E prior \in -1..0 : IF prior = -1 THEN TRUE ELSE IF ballot > 0 THEN Rendered_SA(ballot - 1)"#))
    #expect(rendered.contains(#"prior = -1 \/ (IF ballot > 0 THEN Rendered_SA_defined(ballot - 1) ELSE FALSE)"#))
    let unsafe = source.replacingOccurrences(of: "SA(ballot - 1)", with: "SA(prior)")
    let refused = Gate.check(source: unsafe, file: "Unsafe.swift")
    #expect(refused.models.isEmpty)
    #expect(refused.diagnostics.contains { $0.message.contains("calls itself") })
  }

  @Test("bounded LET lowering respects an inner operator shadow")
  func boundedLocalRecursionLoweringRespectsInnerShadow() throws {
    let expression: StateExpr = .letIn([
      LocalOperator("Loop", parameters: ["value"], domain: .setLiteral([.int(0)]), body: .int(0))
    ], .letIn([
      LocalOperator("Loop", parameters: ["value"], domain: .setLiteral([.int(0)]), body: .add(.variable("value"), .int(10)))
    ], .functionApply(.variable("Loop"), .int(0))))

    #expect(try compiledValue(expression) == .int(10))
  }

  @Test("bounded LET lowering respects a shadowing value binding")
  func boundedLocalRecursionLoweringRespectsValueShadow() throws {
    let expression: StateExpr = .letIn([
      LocalOperator("Loop", parameters: ["value"], domain: .setLiteral([.int(0)]), body: .int(0))
    ], .letValue(
      "Loop",
      .functionLiteral(.setLiteral([.int(0)]), "value", .add(.variable("value"), .int(20))),
      .functionApply(.variable("Loop"), .int(0))
    ))

    #expect(try compiledValue(expression) == .int(20))
  }

  @Test("LET operators evaluate recursively and shadow outer operators")
  func evaluatesLocalRecursiveOperator() throws {
    let sumTo = LocalOperator(
      "SumTo",
      parameters: ["number"],
      body: .ifThenElse(
        .equal(.variable("number"), .int(0)),
        .int(0),
        .add(
          .variable("number"),
          .recursiveCall("SumTo", [.subtract(.variable("number"), .int(1))])
        )
      )
    )
    let expression: StateExpr = .letIn([sumTo], .recursiveCall("SumTo", [.int(4)]))

    #expect(try compiledValue(expression) == .int(10))
  }

  @Test("terminating recursive operators evaluate beyond host call depth")
  func evaluatesDeepTerminatingRecursion() throws {
    let sumTo = LocalOperator(
      "SumTo",
      parameters: ["number"],
      body: .ifThenElse(
        .equal(.variable("number"), .int(0)),
        .int(0),
        .add(
          .variable("number"),
          .recursiveCall("SumTo", [.subtract(.variable("number"), .int(1))])
        )
      )
    )
    let expression = StateExpr.letIn([sumTo], .recursiveCall("SumTo", [.int(512)]))

    #expect(try compiledValue(expression) == .int(131_328))
  }

  @Test("A local operator has one scoped definition and the call uses that definition")
  func emitsScopedOperator() throws {
    let checked = try checkedModel(source: """
      @TLAModel struct LocalOperatorSource {
        private(set) var source = 0
        var Answer: Int {
          func AddOne(_ number: Int) -> Int { number + 1 }
          return AddOne(41)
        }
        @Invariant var correct: Bool { Answer == 42 }
      }
      """, declaration: "LocalOperatorSource")
    let rendered = try checked.exported().tla
    #expect(rendered.contains("Answer_AddOne(number) == number + 1"))
    #expect(!rendered.contains("RECURSIVE Answer_AddOne"))
    #expect(rendered.contains("Answer == Answer_AddOne(41)"))
  }

  @Test("compiled rendering declares recursive LET operators",
    arguments: ["SumTo", "WF_sum", "SF_sum", "_1", "TRUE", "FALSE", "BOOLEAN", "STRING"])
  func rendersRecursiveLetOperatorDeclaration(name: String) throws {
    let sumTo = LocalOperator(
      name,
      parameters: ["number"],
      body: .ifThenElse(
        .equal(.variable("number"), .int(0)),
        .int(0),
        .add(.variable("number"), .recursiveCall(name, [.subtract(.variable("number"), .int(1))]))
      )
    )
    let spec = TLASpec(name: "RecursiveLocalOperatorSource",
      variables: [.init(name: "used", initialization: .expression(call("Answer")), origin: .source)],
      actions: [], invariants: [],
      formalOperatorDefinitions: [.init(name: "Answer", parameters: [], body: .letIn([sumTo], .recursiveCall(name, [.int(4)])))])

    let compilation = try spec.compile()
    let expected = ["WF_sum": "_WF_sum", "SF_sum": "_SF_sum", "_1": "v_1",
                    "TRUE": "TRUE_1", "FALSE": "FALSE_1", "BOOLEAN": "BOOLEAN_1", "STRING": "STRING_1"][name] ?? name
    let checked = try checkedModel(source: """
      @TLAModel struct RecursiveLocalOperatorSource {
        private(set) var source = 0
        var Answer: Int {
          func \(name)(_ number: Int) -> Int {
            number == 0 ? 0 : number + \(name)(number - 1)
          }
          return \(name)(4)
        }
        @Invariant var correct: Bool { Answer == 10 }
      }
      """, declaration: "RecursiveLocalOperatorSource")
    let rendered = try checked.exported().tla
    let scoped = "Answer_\(name)"
    #expect(rendered.contains("\nRECURSIVE \(scoped)(_)\n"))
    #expect(rendered.contains("\nAnswer == \(scoped)(4)\n"))
    #expect(rendered.contains("\n\(scoped)(number) == IF number = 0 THEN 0 ELSE number + (IF number > 0 THEN \(scoped)(number - 1)"))
    #expect(try compiledValue(.letIn([sumTo], .recursiveCall(name, [.int(4)]))) == .int(10))

    let definitionID = try #require(compilation.semantics.operators.formalDefinitionIDs.first)
    let definition = try #require(compilation.semantics.operators[definitionID])
    guard case .letIn(let operators) = definition.body.operation else {
      Issue.record("Expected a compiled local operator")
      return
    }
    let id = try #require(operators.first)
    let operation = try #require(compilation.semantics.operators[id])
    #expect(compilation.bindings.operatorName(id) == expected)
    #expect(operation.isRecursive)
  }

  @Test("local operator calls validate their arity")
  func rejectsWrongArity() throws {
    let operation = LocalOperator("Only", parameters: ["value"], body: .variable("value"))
    let expression: StateExpr = .letIn([operation], .recursiveCall("Only", []))

    #expect(throws: CompilationDiagnostic.self) {
      try compiledValue(expression)
    }
  }

  @Test("LET value bindings are lexical, capture-safe, and emitted")
  func evaluatesScopedValueBinding() throws {
    let expression: StateExpr = .letValue(
      "value",
      .int(4),
      .add(.variable("value"), .int(1))
    )
    let substituted = StateExpr.substituteVariable(
      "value",
      .int(99),
      in: expression
    )

    #expect(try compiledValue(expression, values: [("value", .int(0))]) == .int(5))
    #expect(try compiledValue(substituted, values: [("value", .int(0))]) == .int(5))
    let checked = try checkedModel(source: """
      @TLAModel struct Scoped {
        private(set) var value = 0
        @Action mutating func copy() { let value = 4; self.value = value + 1 }
      }
      """, declaration: "Scoped")
    let rendered = try checked.exported().tla
    #expect(rendered.contains("copy == LET value2 == 4 IN value' = value2 + 1"))
  }
}
