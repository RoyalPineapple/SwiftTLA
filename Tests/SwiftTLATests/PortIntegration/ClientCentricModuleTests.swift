import UpstreamFormalModules
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

@Suite("ClientCentric formal module")
struct ClientCentricModuleTests {
  private static func source(valuesArgument: String = #"ModuleArgument("Values", value: SetExpr<Int>.literal(7)),"#) -> String {
    """
    @TLAModel enum ClientCentricProbe {
        struct Operation {
            let op: String
            let key: Int
            let value: Int
        }
        struct State { var result: Operation = Operation(op: "read", key: 0, value: 0) }
        enum Step: String, CaseIterable, Sendable { case update }
        static var spec: TLASpec {
            #spec(State.self, actions: Step.self) { state in
                Instance("CC", of: ClientCentric.module, with: [
                    ModuleArgument("Keys", value: SetExpr<Int>.literal(4)),
                    \(valuesArgument)
                ])
                Do(Step.update) { state.result.set(ModuleCall(as: Operation.self, "CC", "w", 4, 7)) }
            }
        }
    }
    """
  }

  private static var linked: [any TLALinked.Type] {
    [Folds.self, FunctionsModule.self, ClientCentric.self, KeyValueStoreUtil.self]
  }

  @Test("typed ClientCentric helpers preserve the parameterized module and explicit instance")
  func typedConstructorsUseTheNamedInstance() throws {
    guard case .librarySource(let helpers) = ClientCentric.tlaLinkage else {
      Issue.record("Expected the constructor helpers to come from the linked authored library")
      return
    }
    #expect(!helpers.contains("FormalDefinition("))
    let model = try CompiledModel(source: Self.source(), declarationNamed: "ClientCentricProbe", linked: Self.linked)
    let bundle = try model.render().tlaBundle
    let library = try #require(bundle.imports.first { $0.name == "ClientCentric" })
    #expect(bundle.tla.contains("CC == INSTANCE ClientCentric WITH Keys <- {4}, Values <- {7}"))
    #expect(!bundle.tla.contains("ClientCentric == INSTANCE"))
    #expect(library.tla.contains("EXTENDS"))
    #expect(library.tla.contains("Util"))
    #expect(library.tla.split(separator: "\n").filter { $0.hasPrefix("w(") }.count == 1)
    #expect(library.tla.split(separator: "\n").filter { $0.hasPrefix("r(") }.count == 1)

    for (constructor, kind) in [("r", "read"), ("w", "write")] {
      var specification = model.parsedSpecification
      let construction = StateExpr.operatorApplication(.reference("CC!\(constructor)", arity: 2), [
        .value(.int(4)), .value(.int(7))
      ])
      specification.variables.append(NamedVar(name: "constructedOperation", initialization: .expression(construction),
        origin: .compiler))
      let output = try renderedInitialValue(named: "constructedOperation", in: specification.compile())
      #expect(output == .record(["op": .string(kind), "key": .int(4), "value": .int(7)]))
    }
  }

  @Test("a typed module instance requires its declared parameter bindings")
  func rejectsTheWrongInstanceParameter() throws {
    let controls = [
      (#"ModuleArgument("Missing", value: SetExpr<Int>.literal(7)),"#,
        "Instance arguments must name declarations exported by 'ClientCentric'."),
      ("", "Instance of 'ClientCentric' is missing bindings for: Values.")
    ]
    for (argument, message) in controls {
      do {
        _ = try CompiledModel(source: Self.source(valuesArgument: argument),
          declarationNamed: "ClientCentricProbe", linked: Self.linked)
        Issue.record("Expected an invalid ClientCentric instance to fail")
      } catch let diagnostic as SourceParseDiagnostic {
        #expect(diagnostic.message == message)
      }
    }
  }

  @Test("an instance resolves namespaced executable operators")
  func instanceResolvesSnapshotIsolation() throws {
    let keys = SetExpr<TestKey>(.key)
    let values = SetExpr<TestValue>(.none)
    let initial = StateExpr.functionLiteral(keys.stateExpr, "key", .value(.string("none")))
    let snapshot = ModuleCall(
      as: Bool.self,
      "CC", "SnapshotIsolation", Expr<Function<TestKey, TestValue>>(initial),
      Expr<SetExpr<TupleExpr<Int>>>(.setLiteral([]))
    )
    let consumer = TLASpec("ClientCentricConsumer") {
      Import(KeyValueStoreUtil.module)
      Instance("CC", of: ClientCentric.module, with: [
        ModuleArgument("Keys", value: keys),
        ModuleArgument("Values", value: values)
      ])
      Invariant("SnapshotIsolation") { snapshot.raw }
    }

    let compilation = try consumer.compile()
    #expect(try FormalModuleClosure.resolve(root: consumer).entries.map(\.module.name)
      == ["Folds", "Functions", "Util", "ClientCentric", "ClientCentricConsumer"])
    #expect(compilation.layout.moduleInstances.map(\.namespace) == ["CC"])
    let operation = try #require(compilation.bindings.sourceOperators["CC!SnapshotIsolation"])
    #expect(compilation.bindings.operatorName(operation) == "CC!SnapshotIsolation")
    // The empty transaction set has no element type, so the typed export refuses this model. A typed model
    // that calls CC!SnapshotIsolation is exported by the KVsnap corpus tests; the INSTANCE line itself by
    // "a named instance retains source identity and a distinct emitted namespace".
    #expect(throws: CompilationDiagnostic.self) { try compilation.productExport() }
  }

  @Test("a selected injective function can concatenate as a TLA sequence")
  func chosenFunctionConcatenatesAsSequence() throws {
    let selected = StateExpr.choose(
      .functionSet(.integerRange(.int(1), .int(2)), .setLiteral([.int(1), .int(2)])),
      "f",
      .operatorApplication(.reference("IsInjective", arity: 1), [.value(.variable("f"))])
    )
    let expression = StateExpr.tupleConcatenate(.tupleLiteral([]), selected)
    let value = try compiledValue(
      expression,
      formalOperators: try FormalModuleClosure.resolve(root: FunctionsModule.module)
        .linkedOperators.formalOperatorDefinitions
    )
    guard case .tuple(let values) = value else {
      Issue.record("An injective function choice must be consumable as a formal sequence.")
      return
    }
    #expect(Set(values) == [.int(1), .int(2)])
  }

  private enum TestKey: String, FiniteTLAValueDomain {
    case key = "k"
    static var defaultValue: Self { .key }
    static let finiteValues: [Self] = [.key]
  }

  private enum TestValue: String, FiniteTLAValueDomain {
    case none
    static var defaultValue: Self { .none }
    static let finiteValues: [Self] = [.none]
  }
}
