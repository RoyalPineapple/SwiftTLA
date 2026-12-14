import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Specification builder")
struct SpecBuilderTests {
  private enum ReservedOptionalValue: String, NoneEncodedOptionalElement, TLAValueType {
    case none

    static var defaultValue: Self { .none }
  }

  @Test("preserves source order across many declarations")
  func preservesSourceOrderAcrossManyDeclarations() {
    let spec = TLASpec("Ordered") {
      Variable("first", 0)
      Variable("second", 0)
      Variable("third", 0)
      Variable("fourth", 0)
      Variable("fifth", 0)
      Variable("sixth", 0)
      Variable("seventh", 0)
      Variable("eighth", 0)
      Variable("ninth", 0)
      Variable("tenth", 0)
      Variable("eleventh", 0)
      Variable("twelfth", 0)
    }

    #expect(spec.variables.map(\.name) == [
      "first", "second", "third", "fourth", "fifth", "sixth",
      "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth"
    ])
  }

  @Test("variable declarations require an explicit initial value")
  func variableDeclarationsRequireExplicitInitialValue() {
    let values = Var<SetExpr<Int>>("values")
    let specifications = [
      TLASpec("VariableDeclaration") { Variable(values) },
      TLASpec("VariableComponent") { values }
    ]

    for specification in specifications {
      do {
        _ = try specification.compile()
        Issue.record("Expected compilation to reject the variable declaration")
      } catch let diagnostic as CompilationDiagnostic {
        #expect(diagnostic.code == .missingVariableInitializer)
        #expect(diagnostic.path == "variables.values.initialization")
      } catch {
        Issue.record("Expected CompilationDiagnostic, got \(error)")
      }
    }
  }

  @Test("bare typed variables retain their initial values and types in source order")
  func bareVariablesPreserveInitializers() throws {
    let count = Var<Int>("count", 7)
    let ready = Var<Bool>("ready", true)
    let spec = TLASpec("BareVariables") {
      count
      ready
    }

    #expect(spec.variables.map(\.name) == ["count", "ready"])
    #expect(spec.variables.map(\.initialization) == [.value(.int(7)), .value(.bool(true))])
    let compilation = try spec.compile()
    #expect(compilation.layout.variables.map(\.generatedSwiftType) == ["Int", "Bool"])
  }

  @Test("a bare variable preserves an invalid authored value's diagnostic")
  func bareVariablePreservesValueDiagnostic() throws {
    let invalid = Var<ReservedOptionalValue?>("entry", Optional.some(ReservedOptionalValue.none))
    let spec = TLASpec("InvalidBareVariable") { invalid }
    do {
      _ = try spec.compile()
      Issue.record("Expected compilation to reject the reserved formal string.")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .invalidFormalDeclaration)
      #expect(diagnostic.path == "variables.entry.initialization")
      #expect(diagnostic.actual.contains("a wrapped value uses the reserved formal string"))
    }
  }

  @Test("typed shared declarations retain their generated state type")
  func typedSharedDeclarationsRetainGeneratedStateType() throws {
    let compilation = try TLASpec("TypedSharedDeclaration") {
      Variable(Var<Int>("count"), IntRange(1, through: 3).cardinality)
    }.compile()

    #expect(compilation.layout.variables.filter { $0.declaration.origin == .source }.map(\.generatedSwiftType) == ["Int"])
  }

  @Test("typed declaration forms retain values, domains and source order in one builder")
  func mixesTypedDeclarationsInOneBuilder() throws {
    let count = Var<Int>("count", 7)
    let ready = Expr<Bool>(true)
    let domain = IntRange(1, through: 2)
    let spec = TLASpec("MixedDeclarations") {
      count
      Variable(Var<Bool>("ready"), ready)
      for name in ["first", "second"] {
        Variable(Var<Int>(name), in: domain)
      }
    }

    #expect(spec.variables.map(\.name) == ["count", "ready", "first", "second"])
    #expect(spec.variables.map(\.initialization) == [
      .value(.int(7)), .value(.bool(true)), .memberOf(domain.stateExpr), .memberOf(domain.stateExpr)
    ])
    let compiled = try spec.compile()
    #expect(compiled.layout.variables.map(\.generatedSwiftType) == ["Int", "Bool", "Int", "Int"])
  }

  @Test("literal and typed-expression initializers have one compilation identity")
  func literalAndExpressionInitializersShareIdentity() throws {
    let expression = Expr<Int>(.value(.int(1)))
    let literal = try TLASpec("EquivalentInitializer") {
      Variable(Var<Int>("count"), 1)
    }.compile()
    let typedExpression = try TLASpec("EquivalentInitializer") {
      Variable(Var<Int>("count"), expression)
    }.compile()

    #expect(literal.identity == typedExpression.identity)
  }
}
