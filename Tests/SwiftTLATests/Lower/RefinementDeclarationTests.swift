import SwiftTLACompilerSupport
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftParser
import SwiftSyntax
import Testing
import SwiftTLAExport
import SwiftTLAGateCore
import UpstreamParity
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
    let firstClaim = RefinementDecl(name: "FirstClaim", instance: first.reference, operator: .spec, mappings: [.init(value, from: value)])
    let secondClaim = RefinementDecl(name: "SecondClaim", instance: second.reference, operator: .spec, mappings: [.init(value, from: value)])
    var selected = TLASpec("ConcreteIdentity") {
      Variable(value, 0)
      Action("stay") { value.stays }
      first
      second
      firstClaim
      secondClaim
    }
    selected.validationScenarios = [ValidationDeclaration(name: "Case", bindings: []).checking(only: [firstClaim])]
    var other = selected
    other.validationScenarios = [ValidationDeclaration(name: "Case", bindings: []).checking(only: [secondClaim])]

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
    let claim = RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [.init(value, from: value)])
    let foreign = RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [.init(value, from: value)])
    let source = TLASpec("Concrete") {
      Variable(value, 0)
      Action("stay") { value.stays }
      instance
      claim
      ValidationDeclaration(name: "Foreign expectation", bindings: []).expect(foreign, .violated)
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
      RefinementDecl(name: "SecondClaim", instance: second.reference, operator: .spec, mappings: [.init(value, from: count)])
      RefinementDecl(name: "FirstClaim", instance: first.reference, operator: .spec, mappings: [.init(value, from: count)])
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
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [.init(value, from: count)])
    }
    let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: concrete.compile()))
    let refinement = try #require(program.refinements.first)
    #expect(refinement.name == "Refines")
    #expect(refinement.abstract.variableTypes.values.allSatisfy { $0 == .int })
    #expect(refinement.variableMappings.count == 1)
    #expect(refinement.variableMappings.first?.query.expression.resultType == .int)
    #expect(refinement.abstract.behavior.actions.count == 1)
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
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: library ? [] : [.init(state, from: 0)])
    }

    let compilation = try concrete.compile()
    let resolved = try #require(compilation.layout.moduleInstances.first)
    #expect(resolved.namespace == name)
    #expect(resolved.formalName == expected)
    let definition = library ? """
      @TLALibrary enum Abstract { static func spec() -> Bool { true } }
      """ : """
      @TLAName("\(resolved.formalName)") @TLAModel struct Abstract {
        private(set) var state = 0
        @Action mutating func stay() {}
      }
      """
    let source = """
      \(definition)
      @TLAModel struct Concrete {
        private(set) var count = 0
        @Action mutating func hold() {}
        @Refinement var Refines: Abstract { Abstract(\(library ? "" : "state: 0")) }
      }
      """
    let result = Gate.check(source: source, file: "Concrete.swift")
    if library {
      #expect(result.models.isEmpty)
      #expect(result.diagnostics.contains { $0.message.contains("`Abstract` is not a `@TLAModel`") })
      return
    }
    try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
    let checked = try #require(result.models.first { $0.name.swift == "Concrete" })
    let bundle = try checked.exported().comparisonBundle(checking: [TLAName("Refines")!], checkDeadlock: false)
    let output = bundle.root.tla
    let instanceRange = try #require(output.range(of: "\nRefines_target == INSTANCE \(expected) WITH state <- 0\n"))
    let refinementRange = try #require(output.range(of: "\nRefines == Refines_target!Spec\n"))
    #expect(instanceRange.lowerBound < refinementRange.lowerBound)
    #expect(bundle.imports.map(\.name) == [expected])
    #expect(bundle.cfg.contains("PROPERTY Refines"))
  }

  @Test("missing instance declaration fails during linking")
  func rejectsUndeclaredInstance() {
    let abstract = TLASpec("Abstract") {
      FormalDefinition("Spec", parameters: [], body: true)
    }
    let instance = Instance("C", of: abstract)
    let concrete = TLASpec("Concrete") {
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [])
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
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [])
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
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec,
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
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [.init(abstractValue, from: concreteValue)])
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
      RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [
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
