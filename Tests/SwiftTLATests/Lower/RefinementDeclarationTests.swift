import CompilerFixtures
import SwiftTLACompilerSupport
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA

@Suite("typed refinement declarations")
struct RefinementDeclarationTests {
  @Test("selecting a refinement changes the compiled model identity")
  func refinementSelectionContributesToIdentity() throws {
    let value = Var<Int>("value")
    let abstract = TLASpec("AbstractIdentity") {
      Variable(value, 0)
      Action("stay") { value.stays }
    }
    let first = Instance("First", of: abstract)
    let second = Instance("Second", of: abstract)
    let firstClaim = Refinement(_name: "FirstClaim", instance: first, mappings: [.init(value, from: value)])
    let secondClaim = Refinement(_name: "SecondClaim", instance: second, mappings: [.init(value, from: value)])
    var selected = TLASpec("ConcreteIdentity") {
      Variable(value, 0)
      Action("stay") { value.stays }
      first
      second
      firstClaim
      secondClaim
    }
    selected.validationScenarios = [Validation("Case") {}.checking(only: [firstClaim])]
    var other = selected
    other.validationScenarios = [Validation("Case") {}.checking(only: [secondClaim])]

    #expect(try selected.compile().identity != other.compile().identity)
  }

  @Test("scenario expectations reject a foreign refinement with the same display name")
  func rejectsForeignRefinementExpectation() throws {
    let value = Var<Int>("value")
    let abstract = TLASpec("Abstract") {
      Variable(value, 0)
      Action("stay") { value.stays }
    }
    let instance = Instance("Target", of: abstract)
    let claim = Refinement(_name: "Refines", instance: instance, mappings: [.init(value, from: value)])
    let foreign = Refinement(_name: "Refines", instance: instance, mappings: [.init(value, from: value)])
    let source = TLASpec("Concrete") {
      Variable(value, 0)
      Action("stay") { value.stays }
      instance
      claim
      Validation("Foreign expectation") {}.expect(foreign, .violated)
    }
    do {
      _ = try source.compile()
      Issue.record("A distinct refinement handle must not resolve by name")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .unknownReference)
      #expect(diagnostic.path == "validation.Foreign expectation")
    }
  }

  @Test("refinement typing preserves resolved instance identities independently of property order")
  func preservesResolvedTargets() throws {
    let value = Var<Int>("value")
    let abstract = TLASpec("AbstractTarget") {
      Variable(value, 0)
      Action("stay") { value.stays }
    }
    let first = Instance("First", of: abstract)
    let second = Instance("Second", of: abstract)
    let count = Var<Int>("count")
    let source = TLASpec("ConcreteTargets") {
      Variable(count, 0)
      Action("stay") { count.stays }
      first
      second
      Refinement(_name: "SecondClaim", instance: second, mappings: [.init(value, from: count)])
      Refinement(_name: "FirstClaim", instance: first, mappings: [.init(value, from: count)])
    }
    let compilation = try source.compile()
    let inputs = try SourceTypeResolver().resolve(in: compilation)
    let program = try IRProgram(inputs: inputs)
    for refinements in [inputs.refinements, program.refinements] {
      #expect(refinements.map(\.name) == ["SecondClaim", "FirstClaim"])
      #expect(refinements.map(\.id) == compilation.refinements.map(\.id))
      #expect(refinements.map(\.id) == program.layout.properties.map(\.id))
      #expect(refinements.map(\.instance) == compilation.refinements.map(\.instance))
      #expect(refinements.map(\.operator) == compilation.refinements.map(\.operator))
      let namespaces = try refinements.map { refinement in
        try #require(program.layout.moduleInstances.first { $0.id == refinement.instance }).namespace
      }
      #expect(namespaces == ["Second", "First"])
      #expect(refinements.allSatisfy { $0.operator == .spec })
    }
  }

  @Test("native refinement inputs retain typed abstract state and resolved mappings")
  func resolvesAbstractProgramAndMappings() throws {
    let value = Var<Int>("value")
    let abstract = TLASpec("AbstractCounter") {
      Variable(value, 0)
      Action("advance") { value.becomes(value + 1).when(value < 2) }
    }
    let count = Var<Int>("count")
    let instance = Instance("Counter", of: abstract)
    let concrete = TLASpec("ConcreteCounter") {
      Variable(count, 0)
      Action("advance") { count.becomes(count + 1).when(count < 2) }
      instance
      Refinement(_name: "Refines", instance: instance, mappings: [.init(value, from: count)])
    }
    let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: concrete.compile()))
    let refinement = try #require(program.refinements.first)
    #expect(refinement.name == "Refines")
    #expect(refinement.abstract.variableTypes.values.allSatisfy { $0 == .int })
    #expect(refinement.variableMappings.count == 1)
    #expect(refinement.variableMappings.first?.query.expression.resultType == .int)
    #expect(refinement.abstract.behavior.actions.count == 1)
  }

  @Test("a mapping cannot bind to a variable with the same name and type in another abstract module")
  func rejectsForeignAbstractOwner() throws {
    let value = Var<Int>("value")
    func abstract(_ name: String) -> TLASpec {
      TLASpec(name) {
        Variable(value, 0)
        Action("stay") { value.stays }
      }
    }
    let instance = Instance("Target", of: abstract("Owner"))
    let count = Var<Int>("count")
    let concrete = TLASpec("Concrete") {
      Variable(count, 0)
      Action("stay") { count.stays }
      instance
      Refinement(_name: "Refines", instance: instance, mappings: [.init(value, from: count)])
    }
    let refinement = try #require(try concrete.compile().refinements.first)
    let owner = try IRProgram(inputs: SourceTypeResolver().resolve(in: refinement.abstract))
    let bound = try CompiledRefinementProgram(source: refinement, abstract: owner)
    #expect(bound.variableMappings.map(\.target.declaration.name) == ["value"])

    let foreign = try IRProgram(inputs: SourceTypeResolver().resolve(in: abstract("Foreign").compile()))
    #expect(foreign.layout.variables.map(\.declaration.name) == ["value"])
    do {
      _ = try CompiledRefinementProgram(source: refinement, abstract: foreign)
      Issue.record("A mapping was bound to a variable of another module")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .compilationIdentityMismatch)
      #expect(diagnostic.path == "refinements.Refines.mappings")
    }
  }

  @Test("direct module rendering follows a linked behavior and refuses a target without one", arguments: [
    (false, "C", "C"), (true, "C", "C"), (false, "TRUE", "TRUE_1"), (true, "TRUE", "TRUE_1"),
    (false, "FALSE", "FALSE_1"), (true, "FALSE", "FALSE_1"),
    (false, "BOOLEAN", "BOOLEAN_1"), (true, "BOOLEAN", "BOOLEAN_1"),
    (false, "STRING", "STRING_1"), (true, "STRING", "STRING_1"),
    (false, "Len", "Len_1"), (true, "Len", "Len_1"),
    (false, "WF_C", "_WF_C"), (true, "WF_C", "_WF_C"), (false, "_1", "v_1"), (true, "_1", "v_1")
  ])
  func rendersLinkedTarget(library: Bool, name: String, expected: String) throws {
    let state = Var<Int>("state", 0)
    let abstract = TLASpec("Abstract") {
      if library {
        FormalDefinition("Spec", parameters: [], body: true)
      } else {
        Variable(state)
        Action("stay") { state.stays }
      }
    }
    let instance = Instance(name, of: abstract)
    let count = Var<Int>("count", 0)
    let concrete = TLASpec("Concrete") {
      Variable(count)
      Action("hold") { count.stays }
      instance
      Refinement(_name: "Refines", instance: instance, mappings: library ? [] : [.init(state, from: 0)])
    }

    let compilation = try concrete.compile()
    if library {
      // The abstract module is written from its typed program; without a behaviour it has no Spec to refine,
      // so the export refuses the refinement instead of writing `Instance!Spec` that names nothing.
      do {
        _ = try compilation.productExport()
        Issue.record("A refinement of a module without a behaviour was exported")
      } catch let diagnostic as CompilationDiagnostic {
        #expect(diagnostic.code == .unsupportedRefinementTarget)
        #expect(diagnostic.path == "export.Concrete.refinements.Refines")
      }
      return
    }
    let bundle = try compilation.productExport().tlaBundle
    let source = bundle.root.tla
    let instanceRange = try #require(source.range(of: "\n\(expected) == INSTANCE Concrete__Refinement0 WITH state <- 0\n"))
    let refinementRange = try #require(source.range(of: "\nRefines == \(expected)!Spec\n"))
    #expect(instanceRange.lowerBound < refinementRange.lowerBound)
    #expect(bundle.imports.map(\.name) == ["Concrete__Refinement0"])
  }

  @Test("missing instance declaration fails during linking")
  func rejectsUndeclaredInstance() {
    let abstract = TLASpec("Abstract") {
      FormalDefinition("Spec", parameters: [], body: true)
    }
    let instance = Instance("C", of: abstract)
    let concrete = TLASpec("Concrete") {
      Refinement(_name: "Refines", instance: instance, mappings: [])
    }

    do {
      _ = try concrete.compile()
      Issue.record("Expected refinement instance linking to fail.")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .unresolvedRefinementInstance)
    } catch {
      Issue.record("Expected a CompilationDiagnostic, got \(error).")
    }
  }

  @Test("missing typed target fails during linking")
  func rejectsMissingTarget() {
    let abstract = TLASpec("Abstract") {
      FormalDefinition("Other", parameters: [], body: true)
    }
    let instance = Instance("C", of: abstract)
    let concrete = TLASpec("Concrete") {
      instance
      Refinement(_name: "Refines", instance: instance, mappings: [])
    }

    do {
      _ = try concrete.compile()
      Issue.record("Expected refinement target linking to fail.")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .unresolvedRefinementTarget)
    } catch {
      Issue.record("Expected a CompilationDiagnostic, got \(error).")
    }
  }

  @Test("parser retains the same refinement source declaration")
  func parserBindsDeclaredInstance() throws {
    let source = """
    {
      let abstractProtocol = TLASpec("AbstractProtocol") {
        Parameter("Value")
        let chosen = Var<SetExpr<Int>>("chosen", SetExpr<Int>())
        Variable(chosen)
        Action("Next") { chosen.stays }
      }
      let C = Instance("C", of: abstractProtocol)
      C
      Refinement(_name: "Refines", instance: C, operator: .spec, mappings: [.init(FormalModuleParameter("Value"), from: SetExpr<Int>(0)), .init(Var<SetExpr<Int>>("chosen"), from: SetExpr<Int>())])
    }
    """
    let closure = try #require(Parser.parse(source: source).statements.first?.item.as(ClosureExprSyntax.self))
    let parsed = ModelParser.parseSpecClosure(named: "Parsed", closure)

    #expect(parsed.diagnostics.isEmpty)
    #expect(parsed.moduleInstances.count == 1)
    #expect(parsed.refinements.count == 1)
    #expect(parsed.refinements.first?.name == "Refines")
    #expect(parsed.refinements.first?.instance.resolves(parsed.moduleInstances[0]) == true)

    let value = FormalModuleParameter("Value")
    let chosen = Var<SetExpr<Int>>("chosen", SetExpr<Int>())
    let abstractProtocol = TLASpec("AbstractProtocol") {
      value
      Variable(chosen)
      Action("Next") { chosen.stays }
    }
    let instance = Instance("C", of: abstractProtocol)
    let builder = TLASpec("Parsed") {
      instance
      Refinement(_name: "Refines", instance: instance, mappings: [
        .init(value, from: SetExpr<Int>(0)),
        .init(chosen, from: SetExpr<Int>())
      ])
    }
    #expect(parsed.moduleInstances == builder.moduleInstances)
    let parsedCompilation = try parsed.compile()
    let builderCompilation = try builder.compile()
    #expect(parsedCompilation.identity == builderCompilation.identity)
  }

  @Test("parser retains typed temporal refinement target")
  func parserRetainsTemporalTarget() throws {
    let source = """
    {
      let abstractProtocol = TLASpec("AbstractProtocol") {
        let chosen = Var<Int>("chosen", 0)
        Variable(chosen)
        Action("Next") { chosen.stays }
      }
      let C = Instance("C", of: abstractProtocol)
      C
      Refinement(_name: "Refines", instance: C, operator: .liveSpec, mappings: [])
    }
    """
    let closure = try #require(Parser.parse(source: source).statements.first?.item.as(ClosureExprSyntax.self))
    let parsed = ModelParser.parseSpecClosure(named: "Parsed", closure)

    #expect(parsed.diagnostics.isEmpty)
    #expect(parsed.refinements.first?.operator == .liveSpec)
  }

  @Test("local operators retain enabledness dependencies in refinement mappings")
  func tracksLocalOperatorEnablednessInRefinementMapping() throws {
    let abstractEnabled = Var<Bool>("abstractEnabled", true)
    let abstract = TLASpec("Abstract") {
      Variable(abstractEnabled)
      Action("advance") {
        abstractEnabled.becomes(false).when(abstractEnabled)
      }
    }
    let concreteValue = Var<Int>("concreteValue", 0)
    let concreteReady = Action("ready") {
      ActionExpr.unchanged(.named(concreteValue.name)).when(concreteValue < 1)
    }
    let concreteAdvance = Action("advance") {
      ActionExpr.and(.guard_(StateExpr.enabled(concreteReady)), concreteValue.becomes(concreteValue + 1))
    }
    let instance = Instance("C", of: abstract)
    let concrete = TLASpec("Concrete") {
      Variable(concreteValue)
      concreteReady
      concreteAdvance
      FormalDefinition("CanAdvance", parameters: [], body: StateExpr.enabled(concreteAdvance))
      instance
      Refinement(
        _name: "Refines",
        instance: instance,
        mappings: [.init(abstractEnabled, from: StateExpr.letIn([
          LocalOperator("Here", parameters: [], body: FormalCall(as: Bool.self, "CanAdvance").stateExpr)
        ], .recursiveCall("Here", [])))]
      )
    }

    let compilation = try concrete.compile()
    let refinement = try #require(compilation.refinements.first)
    let mapping = try #require(refinement.variableMappings.first)
    #expect(mapping.query.enabledActions == Set(compilation.semantics.behavior.actions.map(\.id)))
  }

  @Test("refinement owns instance substitutions")
  func rejectsDuplicateInstanceMapping() {
    let abstractValue = Var<Int>("abstractValue", 0)
    let abstract = TLASpec("Abstract") {
      Variable(abstractValue)
      Action("stay") { abstractValue.stays }
    }
    let concreteValue = Var<Int>("concreteValue", 0)
    let instance = Instance("C", of: abstract, with: [.init("abstractValue", value: 0)])
    let concrete = TLASpec("Concrete") {
      Variable(concreteValue)
      instance
      Refinement(_name: "Refines", instance: instance, mappings: [.init(abstractValue, from: concreteValue)])
    }

    do {
      _ = try concrete.compile()
      Issue.record("Expected duplicate mapping validation to fail.")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .invalidRefinementParameterMapping)
    } catch {
      Issue.record("Expected a CompilationDiagnostic, got \(error).")
    }
  }

  @Test("refinement parameters reject state hidden behind an operator")
  func rejectsStateDependentOperatorMapping() {
    let parameter = FormalModuleParameter("Limit")
    let abstractValue = Var<Int>("abstractValue", 0)
    let abstract = TLASpec("Abstract") {
      parameter
      Variable(abstractValue)
      Action("stay") { abstractValue.stays }
    }
    let concreteValue = Var<Int>("concreteValue", 0)
    let instance = Instance("C", of: abstract)
    let current: Expr<Int> = FormalCall("Current")
    let concrete = TLASpec("Concrete") {
      Variable(concreteValue)
      FormalDefinition("Current", parameters: [], body: concreteValue)
      instance
      Refinement(_name: "Refines", instance: instance, mappings: [
        .init(parameter, from: current),
        .init(abstractValue, from: concreteValue)
      ])
    }

    do {
      _ = try concrete.compile()
      Issue.record("Expected state-dependent parameter binding to fail.")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .stateDependentRefinementParameter)
    } catch {
      Issue.record("Expected a CompilationDiagnostic, got \(error).")
    }
  }
}
