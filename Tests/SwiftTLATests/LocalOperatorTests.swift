@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import SwiftTLAMacros

private func parseClosure(_ source: String) throws -> ClosureExprSyntax {
  try #require(Parser.parse(source: source).statements.first?.item.as(ClosureExprSyntax.self))
}

private func parseExpression(_ source: String) throws -> ExprSyntax {
  try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
}

/// The export of a model whose one variable starts at `initial`: the definitions that `initial` calls are written.
private func exportedModel(
  _ name: String, definitions: [FormalOperatorDefinition], initial: StateExpr
) throws -> String {
  try TLASpec(
    name: name,
    variables: [.init(name: "used", initialization: .expression(initial), origin: .source)],
    actions: [],
    invariants: [],
    formalOperatorDefinitions: definitions
  ).compile().productExport().tlaBundle.tla
}

private func call(_ name: String, _ arguments: StateExpr...) -> StateExpr {
  .operatorApplication(.reference(name, arity: arguments.count), arguments.map { .value($0) })
}

private func renderedLocalOperatorExpression(_ body: StateExpr) throws -> String {
  try exportedModel("LocalOperatorRendering",
    definitions: [.init(name: "Rendered", parameters: [], body: body)], initial: call("Rendered"))
}

private func compiledLocalOperatorSpecification(_ body: StateExpr) throws -> CompiledSpecification {
  try TLASpec(
    name: "LocalOperatorCompilation",
    variables: [],
    actions: [],
    invariants: [],
    formalOperatorDefinitions: [.init(name: "Compiled", parameters: [], body: body)]
  ).compile()
}

@TLAModel
private enum GeneratedTypedLocalRecursionModel {
    struct State {
        var counter: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedTypedLocalRecursionModel") { state in
            FormalDefinition(
                "CountDown",
                parameters: [],
                body: LetRec("Count", over: IntRange(0, through: 4), taking: Int.self, { (recursion: LocalRecursion<Int, Int>, number: WithValue<Int>) in
                    If(number == 0, then: 0, else: recursion(number.expr - 1))
                }, in: { recursion in recursion(4) })
            )
            Invariant("CountsDown") { FormalCall(as: Int.self, "CountDown") == 0 }
            let generatedTypedLocalRecursionModel = Algorithm(label: "GeneratedTypedLocalRecursionModel") {
                Do(Action.advance) {
                    Assign(state.counter, to: state.counter.expr + 1)
                }
            }
            generatedTypedLocalRecursionModel
        }
    }
}

@TLAModel
private enum GeneratedTypedFormalDefinitionAlgorithm {
    struct State {
        var counter: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedTypedFormalDefinitionAlgorithm") { state in
            FormalDefinition("SafeAt", taking: Int.self, Int.self) { ballot, limit in
                LetRec("SA", over: IntRange(0, through: limit), taking: Int.self, { recursion, current in
                    If(current == 0, then: true, else: recursion(current.expr - 1))
                }, in: { recursion in recursion(ballot) })
            }
            let generatedTypedFormalDefinitionAlgorithm = Algorithm(label: "GeneratedTypedFormalDefinitionAlgorithm") {
                Do(Action.advance) {
                    Assign(state.counter, to: state.counter.expr + 1)
                }
            }
            generatedTypedFormalDefinitionAlgorithm
        }
    }
}

@TLAModel
private enum GeneratedTopLevelTypedFormalDefinitionModel {
    struct State {
        var bound: Int = 2
        var counter: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedTopLevelTypedFormalDefinitionModel") { state in
            FormalDefinition("SafeAt", taking: Int.self) { ballot in
                LetRec("SA", over: IntRange(0, through: state.bound.expr), taking: Int.self, { recursion, current in
                    If(current == 0, then: true, else: recursion(current.expr - 1))
                }, in: { recursion in recursion(ballot) })
            }
            Invariant("SafeAtStart") { FormalCall(as: Bool.self, "SafeAt", 0) }
            let generatedTopLevelTypedFormalDefinitionModel = Algorithm(label: "GeneratedTopLevelTypedFormalDefinitionModel") {
                Do(Action.advance) {
                    Assign(state.counter, to: state.counter.expr + 1)
                }
            }
            generatedTopLevelTypedFormalDefinitionModel
        }
    }
}

@Suite("Local TLA+ operators")
struct LocalOperatorTests {
  @Test("unbounded typed recursion runs in the generated checker and exports as a recursive operator")
  func generatedUnboundedLocalRecursion() throws {
    let scenario = try #require(UnboundedLocalRecursionFixture.validationScenarios().first)
    #expect(try scenario.evaluateAssumptions().satisfied)
    let rendered = try compiledFixture(UnboundedLocalRecursionFixture.self, in: "LocalOperatorFixtures.swift").render(validation: scenario.name).tlaBundle.tla
    let declaration = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("RECURSIVE ") })
    let name = try #require(declaration.dropFirst("RECURSIVE ".count).split(separator: "(").first)
    #expect(rendered.contains("\(name)(number) =="))
    #expect(rendered.contains("\(name)(4) = 10"))
  }

  @Test("LET result types follow the body independently of recursive output")
  func localRecursionPreservesBodyResultType() throws {
    let predicate: Expr<Bool> = LetRec("Constant", over: IntRange(0, through: 1), taking: Int.self,
      { (_: LocalRecursion<Int, Int>, _: WithValue<Int>) in 7 },
      in: { recursion in recursion(0) == 7 })
    #expect(try compiledValue(predicate.stateExpr) == .bool(true))

    let message: Expr<String> = LetRec("Constant", over: IntRange(0, through: 1), taking: Int.self,
      { (_: LocalRecursion<Int, Int>, _: WithValue<Int>) in 7 },
      in: { _ in "finished" })
    #expect(try compiledValue(message.stateExpr) == .string("finished"))
  }

  @Test("local operator parsing rejects undecodable declarations", arguments: [
    "parameters: externalParameters, body: 7",
    "parameters: [], domain: makeDomain(), body: 7"
  ])
  func rejectsUndecodableLocalDeclarations(_ declaration: String) throws {
    let expression = try parseExpression("""
      StateExpr.letIn([
        LocalOperator("Bounded", \(declaration))
      ], StateExpr.operatorApplication(.reference("Bounded", arity: 0), []))
      """)
    #expect(SpecParser.decodeStateExpr(expression) == nil)
  }

  @Test("an explicitly absent local operator domain remains unbounded")
  func explicitAbsentLocalDomain() throws {
    let expression = try parseExpression("""
      StateExpr.letIn([
        LocalOperator("Constant", parameters: [], domain: nil, body: 7)
      ], StateExpr.operatorApplication(.reference("Constant", arity: 0), []))
      """)
    let decoded = try #require(SpecParser.decodeStateExpr(expression))
    #expect(try compiledValue(decoded) == .int(7))
  }

  @Test("bounded local calls compile identically from parser and builder syntax")
  func boundedLocalCallsHaveOneCompiledForm() throws {
    let parsed = try #require(SpecParser.decodeStateExpr(try parseExpression("""
      StateExpr.letIn([
        LocalOperator(
          "Count",
          parameters: ["number"],
          domain: StateExpr.integerRange(0, 4),
          body: If(
            StateExpr.variable("number") == 0,
            then: 0,
            else: StateExpr.variable("Count").applying(StateExpr.variable("number") - 1)
          )
        )
      ], StateExpr.variable("Count").applying(4))
      """)))
    let built = StateExpr.letIn([
      .init(
        "Count",
        parameters: ["number"],
        domain: .integerRange(.int(0), .int(4)),
        body: .ifThenElse(
          .equal(.variable("number"), .int(0)),
          .int(0),
          .recursiveCall("Count", [.subtract(.variable("number"), .int(1))])
        )
      )
    ], .recursiveCall("Count", [.int(4)]))

    let parsedCompilation = try compiledLocalOperatorSpecification(parsed)
    let builtCompilation = try compiledLocalOperatorSpecification(built)
    let parsedRendering = try renderedLocalOperatorExpression(parsed)
    let builtRendering = try renderedLocalOperatorExpression(built)
    #expect(parsedRendering == builtRendering)
    let parsedDefinitionID = try #require(parsedCompilation.semantics.operators.formalDefinitionIDs.first)
    let parsedDefinition = try #require(parsedCompilation.semantics.operators[parsedDefinitionID])
    let builtDefinitionID = try #require(builtCompilation.semantics.operators.formalDefinitionIDs.first)
    let builtDefinition = try #require(builtCompilation.semantics.operators[builtDefinitionID])
    guard case .letIn(let parsedOperators) = parsedDefinition.body.operation,
              case .functionApply = parsedDefinition.body.children[0].operation,
              case .operatorReference(let parsedCall) = parsedDefinition.body.children[0].children[0].operation,
              case .value(.integer(4)) = parsedDefinition.body.children[0].children[1].operation,
          case .letIn(let builtOperators) = builtDefinition.body.operation,
              case .functionApply = builtDefinition.body.children[0].operation,
              case .operatorReference(let builtCall) = builtDefinition.body.children[0].children[0].operation,
              case .value(.integer(4)) = builtDefinition.body.children[0].children[1].operation,
          let parsedID = parsedOperators.first,
          let parsedOperator = parsedCompilation.semantics.operators[parsedID],
          let builtID = builtOperators.first,
          let builtOperator = builtCompilation.semantics.operators[builtID],
          case .ifThenElse = parsedOperator.body.operation,
              case .functionApply = parsedOperator.body.children[2].operation,
              case .operatorReference(let parsedRecursion) = parsedOperator.body.children[2].children[0].operation,
          case .ifThenElse = builtOperator.body.operation,
              case .functionApply = builtOperator.body.children[2].operation,
              case .operatorReference(let builtRecursion) = builtOperator.body.children[2].children[0].operation else {
      Issue.record("Expected one bounded compiled call")
      return
    }
    #expect(parsedCall == parsedOperator.id)
    #expect(parsedRecursion == parsedOperator.id)
    #expect(builtCall == builtOperator.id)
    #expect(builtRecursion == builtOperator.id)
  }

  @Test("operator calls compile identically from parser and builder syntax")
  func operatorCallsHaveOneCompiledForm() throws {
    let parsed = try #require(SpecParser.decodeStateExpr(try parseExpression("""
      StateExpr.letIn([
        LocalOperator(
          "AddOne",
          parameters: ["number"],
          body: StateExpr.variable("number") + 1
        )
      ], StateExpr.variable("AddOne").applying(41))
      """)))
    let operation = LocalOperator(
      "AddOne",
      parameters: ["number"],
      body: .add(.variable("number"), .int(1))
    )
    let built = StateExpr.letIn([operation], .recursiveCall("AddOne", [.int(41)]))

    let parsedCompilation = try compiledLocalOperatorSpecification(parsed)
    let builtCompilation = try compiledLocalOperatorSpecification(built)
    let parsedRendering = try renderedLocalOperatorExpression(parsed)
    let builtRendering = try renderedLocalOperatorExpression(built)
    #expect(parsedRendering == builtRendering)
    let parsedDefinitionID = try #require(parsedCompilation.semantics.operators.formalDefinitionIDs.first)
    let parsedDefinition = try #require(parsedCompilation.semantics.operators[parsedDefinitionID])
    let builtDefinitionID = try #require(builtCompilation.semantics.operators.formalDefinitionIDs.first)
    let builtDefinition = try #require(builtCompilation.semantics.operators[builtDefinitionID])
    guard case .letIn(let parsedOperators) = parsedDefinition.body.operation,
              case .operatorApplication(.reference(let parsedCall, _), let parsedArguments) = parsedDefinition.body.children[0].operation,
          case .letIn(let builtOperators) = builtDefinition.body.operation,
              case .operatorApplication(.reference(let builtCall, _), let builtArguments) = builtDefinition.body.children[0].operation,
          let parsedID = parsedOperators.first,
          let parsedOperator = parsedCompilation.semantics.operators[parsedID],
          let builtID = builtOperators.first,
          let builtOperator = builtCompilation.semantics.operators[builtID],
          parsedArguments.count == 1,
          builtArguments.count == 1,
          case .some(let expression25) = parsedArguments.first,
              case .value(let expression26) = expression25,
              case .value(.integer(41)) = expression26.operation,
          case .some(let expression27) = builtArguments.first,
              case .value(let expression28) = expression27,
              case .value(.integer(41)) = expression28.operation else {
      Issue.record("Expected one operator-style compiled call")
      return
    }
    #expect(parsedCall == parsedOperator.id)
    #expect(builtCall == builtOperator.id)
  }

  @Test("typed unary LET recursion captures state and retains quantifier scope")
  func typedLocalRecursionUsesExistingLetInSemantics() throws {
    let limit = Var<Int>("limit")
    let expression: Expr<Int> = LetRec("SumTo", over: IntRange(0, through: limit), taking: Int.self, { (recursion: LocalRecursion<Int, Int>, number: WithValue<Int>) in
      If(
        number == limit,
        then: 0,
        else: recursion(number.expr + 1)
      )
    }, in: { recursion in
      recursion(0)
    })

    #expect(try compiledValue(expression.stateExpr, values: [("limit", .int(4))]) == .int(0))
  }

  @Test("#spec parsing preserves typed local recursion")
  func sourceSpecificationRetainsTypedLocalRecursion() throws {
    let body = try #require(try syntaxSource(GeneratedTypedLocalRecursionModel.self, in: "LocalOperatorTests.swift").formalOperatorDefinitions.first?.body)
    guard case .letIn(let operators, let call) = body else {
      Issue.record("Expected a compiled local operator")
      return
    }
    #expect(operators.first?.domain == .integerRange(.int(0), .int(4)))
    #expect(call == .recursiveCall("Count", [.int(4)]))
    let compilation = try syntaxSpecification(GeneratedTypedLocalRecursionModel.self, in: "LocalOperatorTests.swift")
    let compiledDefinitionID = try #require(compilation.semantics.operators.formalDefinitionIDs.first)
    let compiledDefinition = try #require(compilation.semantics.operators[compiledDefinitionID])
    guard case .letIn(let compiledOperators) = compiledDefinition.body.operation,
              case .functionApply = compiledDefinition.body.children[0].operation,
              case .operatorReference(let callID) = compiledDefinition.body.children[0].children[0].operation,
              case .value(.integer(4)) = compiledDefinition.body.children[0].children[1].operation else {
      Issue.record("Expected a bound local operator application")
      return
    }
    #expect(callID == compiledOperators.first)
    let rendered = try compilation.productExport().tlaBundle.tla
    // A bounded local recursion is written as a recursive operator whose domain is a CASE guard.
    #expect(rendered.contains("\nCountDown == (LET RECURSIVE Count(_)\n     Count(number) == CASE (number \\in 0..4) -> "
      + "((IF (number = 0) THEN 0 ELSE Count((number - 1)))) IN Count(4))\n"))

    var machine = try GeneratedTypedLocalRecursionModel.Machine.makeMachine()
    try machine.send(.advance)
    #expect(machine.state.counter == 1)
  }

  @Test("typed formal closures retain local recursion through #spec and Algorithm")
  func generatedAlgorithmRetainsTypedFormalDefinition() throws {
    let definition = try #require(
      try syntaxSource(GeneratedTypedFormalDefinitionAlgorithm.self, in: "LocalOperatorTests.swift").formalOperatorDefinitions.first
    )
    #expect(definition.parameters == [.value("value0", typeName: "Int"), .value("value1", typeName: "Int")])
    let compilation = try syntaxSpecification(GeneratedTypedFormalDefinitionAlgorithm.self, in: "LocalOperatorTests.swift")
    let compiledDefinitionID = try #require(compilation.semantics.operators.formalDefinitionIDs.first)
    let compiledDefinition = try #require(compilation.semantics.operators[compiledDefinitionID])
    guard case .letIn(let operators) = compiledDefinition.body.operation else {
      Issue.record("Expected a compiled local operator")
      return
    }
    let id = try #require(operators.first)
    let operation = try #require(compilation.semantics.operators[id])
    #expect(operation.isRecursive)

    var machine = try GeneratedTypedFormalDefinitionAlgorithm.Machine.makeMachine()
    try machine.send(.advance)
    #expect(machine.state.counter == 1)
  }

  @Test("captured formal definitions survive compilation, rendering, and generated execution")
  func generatedTopLevelTypedFormalDefinitionRetainsCapture() throws {
    let definition = try #require(
      try syntaxSource(GeneratedTopLevelTypedFormalDefinitionModel.self, in: "LocalOperatorTests.swift").formalOperatorDefinitions.first
    )
    #expect(definition.parameters == [.value("value0", typeName: "Int")])
    let rendered = try compiledFixture(GeneratedTopLevelTypedFormalDefinitionModel.self, in: "LocalOperatorTests.swift").render().tlaBundle.tla
    // A model with an algorithm passes the state its definitions read as parameters.
    let state = "__GeneratedTopLevelTypedFormalDefinitionModel_state0"
    #expect(rendered.contains("\nSafeAt(value0, \(state)) == SA(value0, \(state))\n"))
    #expect(rendered.contains("\nSA(current, \(state)) == CASE (current \\in 0..\(state)) -> "
      + "((IF (current = 0) THEN TRUE ELSE SA((current - 1), \(state))))\n"))
    #expect(rendered.contains("\nSafeAtStart == SafeAt(0, bound)\n"))

    var machine = try GeneratedTopLevelTypedFormalDefinitionModel.Machine.makeMachine()
    try machine.send(.advance)
    #expect(machine.state.counter == 1)
  }

  @Test("typed local recursion preserves quantified bindings")
  func typedLocalRecursionPreservesQuantifiedBindings() throws {
    let source = """
    {
      FormalDefinition("Bounded", taking: Int.self) { limit in
        LetRec("AtMost", over: IntRange(0, through: limit), taking: Int.self, { (recursion: LocalRecursion<Int, Bool>, number: WithValue<Int>) in
          If(number == 0, then: true, else: Exists(in: IntRange(0, through: number.expr - 1)) { prior in
            recursion(prior.expr) && ForAll(in: IntRange(0, through: number.expr)) { candidate in
              candidate <= number.expr
            }
          })
        }, in: { recursion in recursion(limit) })
      }
    }
    """
    let closure = try parseClosure(source)
    let parsed = SpecParser.parseSpecClosure(named: "Parsed", closure)

    #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
    #expect(parsed.formalOperatorDefinitions.count == 1)
    let body = try #require(parsed.formalOperatorDefinitions.first?.body)
    guard case .letIn(let operators, let call) = body else {
      Issue.record("Expected a local LET expression")
      return
    }
    #expect(operators.count == 1)
    let operation = try #require(operators.first)
    #expect(operation.name == "AtMost")
    #expect(operation.parameters == ["number"])
    #expect(operation.domain == .integerRange(.int(0), .variable("value0")))
    #expect(call == .recursiveCall("AtMost", [.variable("value0")]))
    let compilation = try TLASpec(
      name: "BoundedLocalOperator",
      variables: [.init(name: "used", initialization: .expression(.operatorApplication(
        .reference("Bounded", arity: 1), [.value(.int(2))])), origin: .source)],
      actions: [],
      invariants: [],
      formalOperatorDefinitions: parsed.formalOperatorDefinitions
    ).compile()
    let compiledDefinitionID = try #require(compilation.semantics.operators.formalDefinitionIDs.first)
    let compiledDefinition = try #require(compilation.semantics.operators[compiledDefinitionID])
    guard case .letIn(let compiledOperators) = compiledDefinition.body.operation,
              case .functionApply = compiledDefinition.body.children[0].operation,
              case .operatorReference(let callID) = compiledDefinition.body.children[0].children[0].operation,
              case .boundValue = compiledDefinition.body.children[0].children[1].operation else {
      Issue.record("Expected a bound local operator application")
      return
    }
    #expect(callID == compiledOperators.first)
    let rendered = try compilation.productExport().tlaBundle.tla
    #expect(rendered.contains("\\E"))
    #expect(rendered.contains("\\A"))
    #expect(rendered.contains("\nBounded(value0) == (LET RECURSIVE AtMost(_)\n     AtMost(number) == CASE (number \\in 0..value0) -> "
      + "((IF (number = 0) THEN TRUE ELSE (\\E prior \\in 0..(number - 1) : (IF AtMost(prior) THEN "
      + "(\\A candidate \\in 0..number : (candidate <= number)) ELSE FALSE)))) IN AtMost(value0))\n"))
  }

  @Test("bounded recursion retains scoped values through the general parser fallback")
  func parserRetainsScopedValuesInBoundedRecursion() throws {
    let source = """
    {
      FormalDefinition("SafeAt", taking: Int.self, Int.self) { ballot, value in
        LetRec("SA", over: IntRange(0, through: value), taking: Int.self, { (recursion: LocalRecursion<Int, Bool>, current) in
          current == 0 || Exists(in: IntRange(-1, through: current.expr - 1)) { prior in
            (recursion(prior.expr) && ForAll(in: IntRange(0, through: current.expr)) { candidate in
              Pair.literal(prior.expr, candidate.expr) == Pair.literal(ballot.expr, value.expr)
            })
          }
        }, in: { recursion in recursion(ballot.expr) })
      }
    }
    """
    let closure = try parseClosure(source)
    let parsed = SpecParser.parseSpecClosure(named: "Parsed", closure)

    #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
    let definition = try #require(parsed.formalOperatorDefinitions.first)
    let rendered = try exportedModel("LocalOperatorRendering", definitions: [definition],
      initial: call("SafeAt", .int(1), .int(1)))
    #expect(rendered.contains("\nSafeAt(value0, value1) == (LET RECURSIVE SA(_)\n     SA(current) == CASE (current \\in 0..value1) -> "
      + "((IF (current = 0) THEN TRUE ELSE (\\E prior \\in -1..(current - 1) : (IF SA(prior) THEN "
      + "(\\A candidate \\in 0..current : (<<prior, candidate>> = <<value0, value1>>)) ELSE FALSE)))) IN SA(value0))\n"))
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
    let rendered = try renderedLocalOperatorExpression(expression)
    #expect(rendered.contains("\nRendered == (LET RECURSIVE SA(_)\n     SA(ballot) == CASE (ballot \\in 0..2) -> "
      + "((\\E prior \\in -1..0 : (IF (prior = -1) THEN TRUE ELSE SA(prior)))) IN SA(0))\n"))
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

  @Test("malformed typed local recursion is rejected structurally")
  func parserRejectsMalformedTypedLocalRecursion() throws {
    let source = """
    {
      FormalDefinition("Bad", parameters: [], body: LetRec("Loop", over: IntRange(0, through: 1), taking: Int.self, { recursion in recursion(0) }, in: { recursion in recursion(0) }))
    }
    """
    let closure = try parseClosure(source)
    let parsed = SpecParser.parseSpecClosure(named: "Parsed", closure)

    #expect(parsed.diagnostics.contains { $0.message.contains("FormalDefinition requires") })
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

  @Test("LET operators are emitted as executable TLA+ source")
  func emitsLetInSource() throws {
    let local = LocalOperator("AddOne", parameters: ["number"], body: .add(.variable("number"), .int(1)))
    let rendered = try exportedModel("LocalOperatorSource", definitions: [
      .init(name: "Answer", parameters: [], body: .letIn([local], .recursiveCall("AddOne", [.int(41)])))
    ], initial: call("Answer"))

    #expect(rendered.contains("Answer == (LET AddOne(number) == (number + 1)"))
    #expect(!rendered.contains("RECURSIVE AddOne"))
    #expect(rendered.contains("IN AddOne(41)"))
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
    let rendered = try compilation.productExport().tlaBundle.tla
    if expected.hasPrefix("_") {
      // The binding layer renames a name that TLA+ reserves with an underscore, the prefix of generated
      // names; such a local is written as a top-level function under a generated name.
      #expect(rendered.contains("\nAnswer == __RecursiveLocalOperatorSource_resolvedFunction1(4)\n"))
      #expect(rendered.contains("\n__RecursiveLocalOperatorSource_resolvedFunction1(number) == (IF (number = 0) THEN 0 "
        + "ELSE (number + __RecursiveLocalOperatorSource_resolvedFunction1((number - 1))))\n"))
    } else {
      #expect(rendered.contains("\nAnswer == (LET RECURSIVE \(expected)(_)\n"))
    }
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

  @Test("the macro parser retains LET operator definitions")
  func parserRetainsLocalOperators() throws {
    let source = "StateExpr.letIn([LocalOperator(\"Truth\", parameters: [\"value\"], domain: StateExpr.integerRange(0, 1), body: true)], true)"
    let syntax = try parseExpression(source)
    let parsed = SpecParser.decodeStateExpr(syntax)
    let expected: StateExpr = .letIn(
      [LocalOperator(
        "Truth",
        parameters: ["value"],
        domain: .integerRange(.int(0), .int(1)),
        body: .bool(true)
      )],
      .bool(true)
    )

    #expect(parsed == expected)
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
    let rendered = try renderedLocalOperatorExpression(expression)
    #expect(rendered.contains("LET value == 4 IN (value + 1)"))
  }
}
