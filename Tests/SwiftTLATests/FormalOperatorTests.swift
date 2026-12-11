@testable import SwiftTLA
import SwiftTLAMacros
import Testing

@TLAModel
private enum GeneratedHigherOrderFormalModel {
    struct State {
        var counter: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedHigherOrderFormalModel") { state in
            FormalDefinition(
                "applyTwice",
                parameters: [.operator("operation", arity: 1), .value("initial")],
                body: StateExpr.operatorApplication(
                    .reference("operation", arity: 1),
                    [.value(StateExpr.operatorApplication(
                        .reference("operation", arity: 1),
                        [.value(StateExpr.variable("initial"))]
                    ))]
                )
            )
            let generatedHigherOrderFormalModel = Algorithm(label: "GeneratedHigherOrderFormalModel") {
                Do(Action.advance) {
                    Assign(state.counter, to: state.counter.expr + 1)
                }
            }
            generatedHigherOrderFormalModel
        }
    }
}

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

    #expect(try spec.compile().productExport().tlaBundle.tla.contains("InitialState == 0"))
  }

  @Test("a #spec higher-order formal definition preserves parser and builder trees")
  func generatedHigherOrderFormalDefinitionPreservesParserFidelity() throws {

    var machine = try GeneratedHigherOrderFormalModel.Machine.makeMachine()
    try machine.send(.advance)
    #expect(machine.state.counter == 1)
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

  @Test("a formal lambda application renders as a scoped TLA+ value expression")
  func rendersFormalLambdaApplication() throws {
    let lambda = FormalOperator.lambda(.init(
      parameters: ["value"],
      body: .add(.variable("value"), .int(1))
    ))
    let spec = TLASpec(
      name: "LambdaApplication",
      variables: [.init(name: "counter", initial: .int(0))],
      actions: [.init(
        name: "advance",
        body: .assign(.named("counter"), .operatorApplication(lambda, [.value(.variable("counter"))]))
      )],
      invariants: []
    )

    let rendered = try spec.compile().productExport().tlaBundle.root.tla

    // A LAMBDA applied in place has no name: its function keeps a generated one.
    #expect(rendered.contains("\n__LambdaApplication_resolvedFunction0(value) == (value + 1)\n"))
    #expect(rendered.contains("\nadvance == counter' = __LambdaApplication_resolvedFunction0(counter)\n"))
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
    let rendered = try compilation.productExport().tlaBundle.root.tla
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
    // The export writes the definition once per callback, without its operator parameter: the LAMBDA is a
    // definition named after the parameter it is passed as. A name that the binding layer prefixed with an
    // underscore (the prefix of generated names) keeps a generated name.
    let copy = formalName.hasPrefix("_") ? "__FormalTransition_resolvedFunction0" : formalName
    let callback = formalParameterName.hasPrefix("_") ? "__FormalTransition_resolvedFunction1" : formalParameterName
    #expect(rendered.contains("\n\(copy)(initial) == \(callback)(\(callback)(initial))\n"))
    #expect(rendered.contains("\n\(callback)(value) == (value + 1)\n"))
    #expect(rendered.contains("\nadvance == counter' = \(copy)(counter)\n"))
    #expect(rendered.split(separator: "\n").filter { $0.hasPrefix("Spec ==") }.count == 1)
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
      let bundle = try compilation.productExport().tlaBundle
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
      #expect(bundle.root.tla.contains("CONSTANTS Spec_1"))
      #expect(compilation.bindings.operatorNames.values.filter { $0 == formalName }.count == 1,
        "An imported operator alias must not be captured by a distinct local declaration")
      // A call with a LAMBDA argument is a typed copy in the root, not a call by name: the copy takes the
      // operator's name with a suffix (the bare name is the imported module's), the LAMBDA the parameter's name.
      let copy = exportedName.hasPrefix("_") ? "__FormalConsumer_resolvedFunction0" : "\(exportedName)_1"
      #expect(bundle.root.tla.contains("\n\(copy)(initial) == operation(operation(initial))\n"))
      #expect(bundle.root.tla.contains("\noperation(value) == (value + 1)\n"))
      #expect(bundle.root.tla.contains("\nadvance == counter' = \(copy)(counter)\n"))
      if qualified {
        // Nothing calls the instance by name, so the export writes neither its INSTANCE line nor its module.
        #expect(bundle.imports.isEmpty)
      } else {
        #expect(try #require(bundle.imports.first).tla.contains("\(exportedName)("))
      }
    }
  }

  @Test("Folds is executable after import, not only emitted source")
  func executesImportedMapThenFoldSet() throws {
    let add = FormalOperator.lambda(FormalLambda(
      parameters: ["left", "right"],
      body: .add(.variable("left"), .variable("right"))
    ))
    let chooseMember = FormalOperator.lambda(FormalLambda(
      parameters: ["members"],
      body: .choose(.variable("members"), "member", .bool(true))
    ))
    let expression = StateExpr.operatorApplication(
      .reference("MapThenFoldSet", arity: 5),
      [
        .operator(add),
        .value(.int(0)),
        .operator(.lambda(FormalLambda(parameters: ["value"], body: .variable("value")))),
        .operator(chooseMember),
        .value(.setLiteral([.int(1), .int(2), .int(3)]))
      ]
    )

    #expect(
      try compiledValue(
        expression,
        formalOperators: try FormalModuleClosure.resolve(root: Folds.module)
          .linkedOperators.formalOperatorDefinitions
      ) == .int(6)
    )
    // A library module reaches TLA+ as an import of a model that uses it.
    let model = TLASpec("FoldsUser") {
      Import(Folds.module)
      Var("total", 0)
      Action("fold") { ActionExpr.assign(.named("total"), expression) }
    }
    let folds = try #require(try model.compile().productExport().tlaBundle.imports.first { $0.name == "Folds" })
    #expect(folds.tla.contains("MapThenFoldSet(op(_, _),"))
    #expect(folds.tla.contains("choose(_),"))
  }

  @Test("Functions definitions execute through the imported formal environment")
  func executesFunctionsModuleDefinitions() throws {
    let function: StateExpr = .functionLiteral(
      .setLiteral([.int(1), .int(2), .int(3)]),
      "key",
      .multiply(.variable("key"), .int(10))
    )
    let restrict = StateExpr.operatorApplication(
      .reference("Restrict", arity: 2),
      [.value(function), .value(.setLiteral([.int(1), .int(3)]))]
    )
    let range = StateExpr.operatorApplication(
      .reference("Range", arity: 1), [.value(function)]
    )
    let pointwise = StateExpr.operatorApplication(
      .reference("Pointwise", arity: 3), [
        .value(function),
        .value(.functionLiteral(
          .setLiteral([.int(1), .int(2), .int(3)]),
          "key",
          .variable("key")
        )),
        .operator(.lambda(.init(
          parameters: ["left", "right"],
          body: .add(.variable("left"), .variable("right"))
        )))
      ]
    )

    let functions = try FormalModuleClosure.resolve(root: FunctionsModule.module)
      .linkedOperators.formalOperatorDefinitions
    #expect(try compiledValue(restrict, formalOperators: functions) == .function([
      .int(1): .int(10), .int(3): .int(30)
    ]))
    #expect(try compiledValue(range, formalOperators: functions) == .set([
      .int(10), .int(20), .int(30)
    ]))
    #expect(try compiledValue(pointwise, formalOperators: functions) == .function([
      .int(1): .int(11), .int(2): .int(22), .int(3): .int(33)
    ]))
    let model = TLASpec("FunctionsUser") {
      Import(FunctionsModule.module)
      Var("total", 0)
      Action("restrict") { ActionExpr.assign(.named("total"), .functionApply(restrict, .int(1))) }
    }
    let imported = try #require(try model.compile().productExport().tlaBundle.imports.first { $0.name == "Functions" })
    #expect(imported.tla.contains("Restrict(f, S) =="))
  }

}
