import SwiftTLACompilerSupport
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import Testing
import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import SwiftTLAMacros

@Suite("TLA+ module bundles")
struct TLAModuleBundleTests {
  @Test("an external bundle requires a rooted dependency graph")
  func externalBundleRequiresRootedDependencies() {
    let root = TLAModuleFile(name: "Root", tla: "---- MODULE Root ----\n====\n")
    let imported = TLAModuleFile(name: "Imported", tla: "---- MODULE Imported ----\n====\n")
    let disconnected = TLAModuleBundle.external(root: root, imports: [imported])

    #expect(throws: TLAModuleBundleIntegrityError.unreachableModule(
      module: "Imported",
      root: "Root"
    )) {
      try disconnected.validateDeclaredClosure()
    }

    let connected = TLAModuleBundle.external(
      root: root,
      imports: [imported],
      dependencies: [.init(
        importingModule: "Root",
        importedModule: "Imported",
        structuralPath: ["Root", "Imported"]
      )]
    )
    #expect(throws: Never.self) {
      try connected.validateDeclaredClosure()
    }
  }

  @Test("a compiled bundle rejects an undeclared source file")
  func compiledBundleRejectsUndeclaredSource() throws {
    let compiled = try TLASpec("Root") {
      Var("count", 0)
      Action("stay") { ActionExpr.unchanged(.named("count")) }
    }.compile().productExport().tlaBundle
    let bundle = TLAModuleBundle(
      root: compiled.root,
      imports: compiled.imports + [
        TLAModuleFile(name: "Unexpected", tla: "---- MODULE Unexpected ----\n====\n")
      ],
      provenance: compiled.provenance
    )

    #expect(throws: TLAModuleBundleIntegrityError.undeclaredModule(
      module: "Unexpected",
      root: "Root"
    )) {
      try bundle.validateDeclaredClosure()
    }
  }

  @Test("an import retains source identity while allocating legal file and dependency names", arguments: [
    ("FormalArithmetic", "FormalArithmetic"), ("WF_Arithmetic", "_WF_Arithmetic"),
    ("SF_Arithmetic", "_SF_Arithmetic"), ("_1", "v_1"), ("Sequences", "Sequences_1")
  ])
  func importedOperatorIsBundledAndExecutable(name: String, expected: String) throws {
    let arithmetic = TLASpec(name) {
      DefineRecursive("Twice", params: ["value"]) {
        StateExpr.variable("value") * 2
      }
    }
    let value = Var<Int>("value", 1)
    let consumer = TLASpec("UsesFormalArithmetic") {
      Import(arithmetic)
      Variable(value, 1)
      Invariant("TwiceIsTwo") {
        StateExpr.recursiveCall("Twice", [value.stateExpr]) == 2
      }
    }

    let compilation = try consumer.compile()
    #expect(compilation.description.imports.map(\.name) == [name])
    let bundle = try compilation.productExport().tlaBundle
    #expect(bundle.tla.contains("EXTENDS Integers, FiniteSets, Sequences, \(expected)"))
    #expect(!bundle.tla.contains("Twice(value) =="))
    #expect(bundle.imports.map(\.name) == [expected])
    #expect(try #require(bundle.imports.first).tla.hasPrefix("---- MODULE \(expected) ----\n"))
    #expect(bundle.imports.first?.tla.contains("Twice(") == true)
    try bundle.validateDeclaredClosure()
  }

  @Test("a named instance retains source identity and a distinct emitted namespace", arguments: [
    ("Math", "Math"), ("Init", "Init_1"), ("Next", "Next_1"), ("Spec", "Spec_1"), ("vars", "vars_1"),
    ("Len", "Len_1"), ("TRUE", "TRUE_1"), ("FALSE", "FALSE_1"), ("BOOLEAN", "BOOLEAN_1"), ("STRING", "STRING_1"),
    ("WF_Math", "_WF_Math"), ("SF_Math", "_SF_Math"), ("_1", "v_1")
  ])
  func namedModuleInstanceIsBundled(name: String, expected: String) throws {
    let arithmetic = TLASpec("InstanceArithmetic") {
      DefineRecursive("Twice", params: ["value"]) {
        StateExpr.variable("value") * 2
      }
    }
    let value = Var<Int>("value", 1)
    let consumer = TLASpec("UsesInstanceArithmetic") {
      let math = Instance(name, of: arithmetic)
      math
      Variable(value, 1)
      Action("Stay") { value.stateExpr == 1 }
      Invariant("ValueIsTwoTimesOne") { math.call("Twice", value.stateExpr) == 2 }
    }

    let compilation = try consumer.compile()
    #expect(compilation.layout.moduleInstances.map(\.namespace) == [name])
    let operation = try #require(compilation.bindings.sourceOperators["\(name)!Twice"])
    #expect(compilation.bindings.operatorName(operation) == "\(expected)!Twice")
    let bundle = try compilation.productExport().tlaBundle
    #expect(bundle.tla.contains("\(expected) == INSTANCE InstanceArithmetic"))
    #expect(bundle.tla.contains("ValueIsTwoTimesOne == (\(expected)!Twice(value) = 2)"), "Rendered module: \(bundle.tla)")
    #expect(!bundle.tla.contains("EXTENDS Integers, FiniteSets, Sequences, InstanceArithmetic"))
    #expect(bundle.imports.map(\.name) == ["InstanceArithmetic"])
    let importedModule = try #require(bundle.imports.first)
    #expect(importedModule.tla.contains("Twice(value) =="))
  }

  @Test("an instance keeps recursive calls and allocated exports inside its namespace", arguments: [
    ("CountDown", "Math", "Local", "Math"), ("Len", "Math", "Local", "Math"), ("Spec", "Math", "Local", "Math"),
    ("CountDown", "TRUE", "TRUE_1", "TRUE_2"), ("CountDown", "WF_Math", "_WF_Math", "_WF_Math_1")
  ])
  func namedModuleInstanceKeepsRecursiveCallsQualified(name: String, namespace: String, occupied: String, expected: String) throws {
    let counting = TLASpec("InstanceCounting") {
      DefineRecursive(name, params: ["number"]) {
        let number = StateExpr.variable("number")
        return .ifThenElse(
          .equal(number, .int(0)),
          .int(0),
          .add(.int(1), .recursiveCall(name, [.subtract(number, .int(1))]))
        )
      }
    }
    let value = Var<Int>("value", 3)
    let consumer = TLASpec("UsesInstanceCounting") {
      let math = Instance(namespace, of: counting)
      math
      Variable(value, 3)
      Action("Stay") { value.stateExpr == 3 }
      Invariant("CountsDown") {
        StateExpr.letIn([LocalOperator(occupied, parameters: [], body: .int(99))],
          .and(math.call(name, value.stateExpr) == 3,
            .equal(.operatorApplication(.reference(occupied, arity: 0), []), .int(99))))
      }
    }

    let resolved = try ModuleLinker.resolve(root: consumer)
      .linkedOperators.recursiveFunctions
    #expect(resolved.map(\.name) == ["\(namespace)!\(name)"])
    let compilation = try consumer.compile()
    #expect(compilation.layout.moduleInstances.map(\.namespace) == [namespace])
    let operation = try #require(compilation.bindings.sourceOperators["\(namespace)!\(name)"])
    let formalName = try #require(compilation.bindings.operatorName(operation))
    #expect(formalName.hasPrefix("\(expected)!"))
    let exportedName = try #require(formalName.split(separator: "!").last)
    #expect(!["Len", "Spec"].contains(String(exportedName)))
    let bundle = try compilation.productExport().tlaBundle
    #expect(bundle.root.tla.contains("\(formalName)("))
    #expect(try #require(bundle.imports.first).tla.contains("RECURSIVE \(exportedName)("))
  }

  // A root that declares only definitions has nothing for TLC to check. Its definitions reach TLA+ as an
  // import of a model that uses them, so exporting it as a root is an error, not an empty module.
  @Test("a library module exported as a root is refused with a diagnostic that names the model route")
  func libraryRootIsRefused() throws {
    do {
      _ = try Folds.module.compile().productExport()
      Issue.record("A module of definitions alone was exported as a root")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .rootWithoutBehavior)
      #expect(diagnostic.path == "export.Folds")
      #expect(diagnostic.nextSafeAction.contains("imports this module"))
    }
  }

  @Test("a root whose only behaviour is an assumption still exports")
  func assumptionRootExports() throws {
    let specification = TLASpec("AssumptionOnly") { Assume(StateExpr.equal(.int(1), .int(1))) }
    let module = try specification.compile().productExport().tlaBundle.root.tla
    #expect(module.contains("ASSUME (1 = 1)"))
  }
}
