@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

@Suite("Formal operators")
struct FormalOperatorTests {
  @Test("module-level recursive functions can be passed as operator arguments")
  func passesRecursiveOperator() throws {
    let sum = RecursiveFunc(name: "Sum", params: ["n"], body: .ifThenElse(
      .equal(.variable("n"), .int(0)), .int(0),
      .add(.variable("n"), .recursiveCall("Sum", [.subtract(.variable("n"), .int(1))]))
    ))
    let apply = FormalOperatorDefinition(name: "Apply", parameters: [
      .operator("operation", arity: 1), .value("argument")
    ], body: .operatorApplication(.reference("operation", arity: 1), [.value(.variable("argument"))]))
    let expression = StateExpr.operatorApplication(.reference("Apply", arity: 2), [
      .operator(.reference("Sum", arity: 1)), .value(.int(3))
    ])
    #expect(try compiledValue(expression, recursiveFunctions: [sum], formalOperators: [apply]) == .int(6))
  }

  @Test("a nullary formal operator uses standard TLA+ syntax")
  func rendersNullaryFormalOperatorWithoutParentheses() throws {
    let initialState = FormalOperatorDefinition(
      name: "InitialState",
      parameters: [],
      body: .int(0)
    )
    let spec = TLASpec(
      name: "NullaryFormal",
      variables: [.init(name: "counter", initialization: .expression(
        .operatorApplication(.reference("InitialState", arity: 0), [])), origin: .source)],
      actions: [],
      invariants: [],
      formalOperatorDefinitions: [initialState]
    )

    #expect(try renderedInitialValue(named: "counter", in: spec.compile()) == .int(0))
    let turn = try CheckedTurn(source: """
      @TLAModel struct NullaryFormal {
          private static func InitialState() -> Int { 0 }
          private(set) var counter: Int
          init() { counter = Self.InitialState() }
      }
      """, declaration: "NullaryFormal")
    #expect(try turn.definition("InitialState") == "0")
    #expect(try turn.definition("Init") == "counter = InitialState")
  }

  @Test("a formal lambda is applied by the evaluator, not by Swift")
  func appliesFormalLambda() throws {
    let expression = StateExpr.operatorApplication(
      .lambda(FormalLambda(
        parameters: ["left", "right"],
        body: .add(.variable("left"), .variable("right"))
      )),
      [.value(.int(2)), .value(.int(3))]
    )

    #expect(try compiledValue(expression) == .int(5))
  }

  @Test("compilation rejects formal operator arity mismatches")
  func rejectsFormalOperatorArityMismatches() {
    let specifications = [
      TLASpec(
        name: "LambdaArity",
        variables: [.init(name: "counter", initial: .int(0))],
        actions: [.init(name: "advance", body: .assign(
          .named("counter"),
          .operatorApplication(.lambda(.init(parameters: ["value"], body: .variable("value"))), [])
        ))],
        invariants: []
      ),
      TLASpec(
        name: "ReferenceArity",
        variables: [.init(name: "counter", initial: .int(0))],
        actions: [.init(name: "advance", body: .assign(
          .named("counter"),
          .operatorApplication(.reference("increment", arity: 0), [])
        ))],
        invariants: [],
        formalOperatorDefinitions: [.init(
          name: "increment",
          parameters: [.value("value")],
          body: .add(.variable("value"), .int(1))
        )]
      ),
      TLASpec(
        name: "RecursiveArity",
        variables: [.init(name: "counter", initial: .int(0))],
        actions: [.init(name: "advance", body: .assign(
          .named("counter"),
          .recursiveCall("increment", [])
        ))],
        invariants: [],
        recursiveFuncs: [.init(
          name: "increment",
          params: ["value"],
          body: .add(.variable("value"), .int(1))
        )]
      )
    ]

    for specification in specifications {
      do {
        _ = try specification.compile()
        Issue.record("Expected compilation to reject the formal operator call")
      } catch let diagnostic as CompilationDiagnostic {
        #expect(diagnostic.code == .invalidFormalOperatorApplication)
      } catch {
        Issue.record("Expected CompilationDiagnostic, got \(error)")
      }
    }
  }

  @Test("a formal reference resolves through the formal operator environment")
  func appliesNamedFormalOperator() throws {
    let expression = StateExpr.operatorApplication(
      .reference("increment", arity: 1),
      [.value(.int(4))]
    )
    let increment = FormalOperatorDefinition(
      name: "increment",
      parameters: [.value("value")],
      body: .add(.variable("value"), .int(1))
    )

    #expect(try compiledValue(expression, formalOperators: [increment]) == .int(5))
  }

  @Test("a formal definition receives an operator as formal data")
  func appliesHigherOrderFormalDefinition() throws {
    let applyTwice = FormalOperatorDefinition(
      name: "applyTwice",
      parameters: [.operator("operation", arity: 1), .value("initial")],
      body: .operatorApplication(
        .reference("operation", arity: 1),
        [.value(.operatorApplication(
          .reference("operation", arity: 1),
          [.value(.variable("initial"))]
        ))]
      )
    )
    let increment = FormalOperator.lambda(FormalLambda(
      parameters: ["value"],
      body: .add(.variable("value"), .int(1))
    ))
    let expression = StateExpr.operatorApplication(
      .reference("applyTwice", arity: 2),
      [.operator(increment), .value(.int(4))]
    )

    #expect(
      try compiledValue(expression, formalOperators: [applyTwice]) == .int(6)
    )
  }

  @Test("formal value parameters shadow state variables without changing values",
    arguments: [TLAValue.int(4), .constant("TRUE"), .constant("FALSE"), .constant("BOOLEAN"), .constant("STRING")])
  func formalParametersAreLexicallyScoped(value: TLAValue) throws {
    let identity = FormalOperatorDefinition(
      name: "identity",
      parameters: [.value("value")],
      body: .variable("value")
    )
    let expression = StateExpr.operatorApplication(
      .reference("identity", arity: 1),
      [.value(.value(value))]
    )

    #expect(
      try compiledValue(expression, values: [("value", .int(99))], formalOperators: [identity]) == value
    )
  }

  @Test("unused formal value arguments remain unevaluated")
  func formalValueArgumentsAreLazy() throws {
    let first = FormalOperatorDefinition(
      name: "first",
      parameters: [.value("value"), .value("unused")],
      body: .variable("value")
    )
    let expression = StateExpr.operatorApplication(
      .reference("first", arity: 2),
      [.value(.int(42)), .value(.divide(.int(1), .int(0)))]
    )

    #expect(try compiledValue(expression, formalOperators: [first]) == .int(42))
  }

  @Test("exploration and emitted calls retain specification-owned operator identity", arguments: [
    ("applyTwice", "operation"), ("Len", "operation"), ("Spec", "operation"),
    ("WF_step", "WF_operation"), ("SF_step", "SF_operation"), ("_1", "_2"), ("applyTwice", "IF"),
    ("TRUE", "TRUE"), ("FALSE", "FALSE"), ("BOOLEAN", "BOOLEAN"), ("STRING", "STRING")
  ])
  func appliesFormalOperatorAtTheTransitionBoundary(name: String, parameterName: String) throws {
    let applyTwice = FormalOperatorDefinition(
      name: name,
      parameters: [.operator(parameterName, arity: 1), .value("initial")],
      body: .operatorApplication(
        .reference(parameterName, arity: 1),
        [.value(.operatorApplication(
          .reference(parameterName, arity: 1),
          [.value(.variable("initial"))]
        ))]
      )
    )
    let increment = FormalOperator.lambda(FormalLambda(
      parameters: ["value"],
      body: .add(.variable("value"), .int(1))
    ))
    let spec = TLASpec(
      name: "FormalTransition",
      variables: [NamedVar(name: "counter", initial: .int(0))],
      actions: [NamedAction(
        name: "advance",
        body: .assign(
          .named("counter"),
          .operatorApplication(
            .reference(name, arity: 2),
            [.operator(increment), .value(.variable("counter"))]
          )
        )
      )],
      invariants: [NamedStatePredicate(
        name: "bounded",
        body: .lessOrEqual(.variable("counter"), .int(2))
      )],
      constraints: [.init(.lessOrEqual(.variable("counter"), .int(2)))],
      formalOperatorDefinitions: [applyTwice]
    )

    let compilation = try spec.compile()
    let operation = try #require(compilation.semantics.operators.formalDefinitionIDs.first)
    let formalName = try #require(compilation.bindings.operatorName(operation))
    #expect(compilation.bindings.sourceOperators[name] == operation)
    if let expected = ["WF_step": "_WF_step", "SF_step": "_SF_step", "_1": "v_1",
                       "TRUE": "TRUE_1", "FALSE": "FALSE_1", "BOOLEAN": "BOOLEAN_1", "STRING": "STRING_1"][name] {
      #expect(formalName == expected)
    }
    let definition = try #require(compilation.semantics.operators[operation])
    let firstParameter = try #require(definition.parameters.first)
    guard case .operator(let parameter, let arity) = firstParameter else {
      Issue.record("Expected the declared operator parameter")
      return
    }
    #expect(arity == 1)
    let formalParameterName = try #require(compilation.bindings.operatorName(parameter))
    if let expected = ["WF_operation": "_WF_operation", "SF_operation": "_SF_operation", "_2": "v_2", "IF": "_IF",
                       "TRUE": "TRUE_2", "FALSE": "FALSE_2", "BOOLEAN": "BOOLEAN_2", "STRING": "STRING_2"][parameterName] {
      #expect(formalParameterName == expected)
    }
    #expect(!["Len", "Spec"].contains(formalName))

    // The exported first-order helper calls its specialized closure twice.
    let turn = try CheckedTurn(source: """
      @TLAModel struct FormalTransition {
          private(set) var counter = 0
          private static func \(name)(_ \(parameterName): (Int) -> Int, _ initial: Int) -> Int {
              \(parameterName)(\(parameterName)(initial))
          }
          @Action mutating func advance() { counter = Self.\(name)({ value in value + 1 }, counter) }
          @Invariant var bounded: Bool { counter <= 2 }
          @Constraint var valid: Bool { counter <= 2 }
      }
      """, declaration: "FormalTransition")
    let stem = ["WF_step": "_WF_step", "SF_step": "_SF_step", "_1": "v_1"][name] ?? name
    let helper = ["Len", "Spec", "TRUE", "FALSE", "BOOLEAN", "STRING"].contains(name) ? name + "__2" : stem
    let callback = stem + "_" + parameterName
    #expect(try turn.definition("advance") == "counter' = \(helper)(counter)")
    #expect(try turn.definition(helper) == "\(callback)(\(callback)(initial))")
    #expect(try turn.definition(callback) == "argument0 + 1")
    #expect(try turn.definition("Spec") == #"Init /\ [][Next]_counter"#)
  }

  @Test("imported and instance-qualified formal calls retain exported operator names",
    arguments: ["applyTwice", "Len", "Spec", "WF_step", "SF_step", "_1", "TRUE", "FALSE", "BOOLEAN", "STRING"])
  func resolvesImportedFormalOperators(name: String) throws {
    let increment = FormalOperator.lambda(FormalLambda(
      parameters: ["value"],
      body: .add(.variable("value"), .int(1))
    ))
    let library = TLASpec(
      name: "FormalLibrary",
      variables: [],
      actions: [],
      invariants: [],
      formalOperatorDefinitions: [FormalOperatorDefinition(
        name: name,
        parameters: [.operator("operation", arity: 1), .value("initial")],
        body: .operatorApplication(
          .reference("operation", arity: 1),
          [.value(.operatorApplication(
            .reference("operation", arity: 1),
            [.value(.variable("initial"))]
          ))]
        )
      )]
    )
    for qualified in [false, true] {
      let reference = qualified ? "Operators!\(name)" : name
      let consumer = TLASpec(
        name: "FormalConsumer",
        variables: [NamedVar(name: "counter", initial: .int(0))],
        actions: [NamedAction(
          name: "advance",
          body: .assign(
            .named("counter"),
            .letIn([
              LocalOperator("Len_1", parameters: [], body: .int(0)),
              LocalOperator("Spec_1_1", parameters: [], body: .int(0)),
              LocalOperator("_WF_step", parameters: [], body: .int(0)),
              LocalOperator("_SF_step", parameters: [], body: .int(0)),
              LocalOperator("v_1", parameters: [], body: .int(0)),
              LocalOperator("TRUE_1", parameters: [], body: .int(0)),
              LocalOperator("FALSE_1", parameters: [], body: .int(0)),
              LocalOperator("BOOLEAN_1", parameters: [], body: .int(0)),
              LocalOperator("STRING_1", parameters: [], body: .int(0))
            ],
              .operatorApplication(
                .reference(reference, arity: 2),
                [.operator(increment), .value(.variable("counter"))]
              )
            )
          )
        )],
        invariants: [.init(name: "keepsModelValue", body: .equal(
          .value(.constant("Spec_1")), .value(.constant("Spec_1"))
        ))],
        constraints: [.init(.lessOrEqual(.variable("counter"), .int(2)))],
        imports: qualified ? [] : [library],
        moduleInstances: qualified ? [.init("Operators", of: library)] : []
      )

      let compilation = try consumer.compile()
      let operation = try #require(compilation.bindings.sourceOperators[reference])
      let formalName = try #require(compilation.bindings.operatorName(operation))
      let exportedName = try #require(formalName.split(separator: "!").last)
      #expect(!["Len", "Spec"].contains(String(exportedName)))
      if let expected = ["WF_step": "_WF_step", "SF_step": "_SF_step", "_1": "v_1",
                         "TRUE": "TRUE_1", "FALSE": "FALSE_1", "BOOLEAN": "BOOLEAN_1", "STRING": "STRING_1"][name] {
        #expect(String(exportedName) == expected)
      }
      #expect(!compilation.moduleMetadata.modelValueNames.contains(formalName),
        "An imported operator alias must stay distinct from the caller's model value")
      #expect(compilation.bindings.operatorNames.values.filter { $0 == formalName }.count == 1,
        "An imported operator alias must not be captured by a distinct local declaration")
    }

    // A linked Swift library contributes its referenced helpers directly to the consumer.
    let source = """
      @TLALibrary enum FormalLibrary {
          static func \(name)(_ operation: (Int) -> Int, _ initial: Int) -> Int { operation(operation(initial)) }
      }
      """
    let client = """
      import Operations
      @TLAModel struct FormalConsumer {
          enum Token: CaseIterable { case Spec_1 }
          private(set) var counter = 0
          private(set) var value = Token.Spec_1
          @Action mutating func advance() { counter = FormalLibrary.\(name)({ value in value + 1 }, counter) }
          @Constraint var valid: Bool { counter <= 2 }
          @Invariant var keepsModelValue: Bool { value == Token.Spec_1 }
      }
      """
    let result = Gate.check(sources: [("Consumer.swift", client)], libraries: ["Operations": [("Library.swift", source)]])
    try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
    let module = try #require(result.models.first).exported()
    let helper = "FormalLibrary_" + name
    #expect(module.imports.isEmpty)
    #expect(module.tla.contains("CONSTANT Spec_1"))
    #expect(module.tla.contains("keepsModelValue == value = Spec_1"))
    #expect(module.tla.contains("counter' = \(helper)(counter)"))
    #expect(module.tla.contains("\(helper)(initial) == \(helper)_operation(\(helper)_operation(initial))"))
    #expect(module.tla.contains("\(helper)_operation(argument0) == argument0 + 1"))
  }
}
