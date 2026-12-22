import SwiftTLAGateCore
import SwiftTLAExport
@testable import UpstreamParity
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
    let compiled = try CheckedTurn(source: """
      @TLAModel struct Root {
        private(set) var count = 0
        @Action mutating func stay() {}
      }
      """, declaration: "Root").bundle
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
    let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
    let consumerSource = """
      import \(expected)
      @TLAModel struct UsesFormalArithmetic {
        private(set) var value = 1
        @Invariant var TwiceIsTwo: Bool { \(name).Twice(value) == 2 }
      }
      """
    let library = """
      @TLALibrary enum \(name) {
        static func Twice(_ value: Int) -> Int { value * 2 }
      }
      """
    let files = [("UsesFormalArithmetic.swift", consumerSource)]
    let input = Gate.check(sources: files, libraries: [expected: [("Arithmetic.swift", library)]])
    try #require(input.diagnostics.isEmpty, "\(input.diagnostics)")
    let checked = try #require(input.models.first)
    let bundle = try checked.exported().comparisonBundle(checking: [], checkDeadlock: false, identity: program.identity)
    // The checked export closes over library functions in the consumer's own module.
    let helper = name.hasPrefix("WF_") || name.hasPrefix("SF_") ? "_\(name)_Twice" : "\(name)_Twice"
    #expect(bundle.tla.contains("\(helper)(value2) == value2 * 2\n"))
    #expect(bundle.tla.contains("TwiceIsTwo == \(helper)(value) = 2\n"))
    #expect(bundle.imports.isEmpty)
    try bundle.validateDeclaredClosure()
    #expect(!Gate.check(sources: files).diagnostics.isEmpty)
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
    let turn = try CheckedTurn(source: """
      @TLALibrary enum \(name) {
        static func Twice(_ value: Int) -> Int { value * 2 }
      }
      @TLAModel struct UsesInstanceArithmetic {
        private(set) var value = 1
        @Action mutating func Stay() { #when(value == 1) }
        @Invariant var ValueIsTwoTimesOne: Bool { \(name).Twice(value) == 2 }
      }
      """, declaration: "UsesInstanceArithmetic")
    let helper = name.hasPrefix("WF_") || name.hasPrefix("SF_") ? "_\(name)_Twice" : "\(name)_Twice"
    #expect(try turn.definition(helper) == "value2 * 2")
    #expect(try turn.definition("ValueIsTwoTimesOne") == "\(helper)(value) = 2")
    #expect(turn.bundle.imports.isEmpty)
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
    let turn = try CheckedTurn(source: """
      @TLALibrary enum \(namespace) {
        static func \(name)(_ number: Int) -> Int {
          if number == 0 { 0 } else { 1 + \(name)(number - 1) }
        }
      }
      @TLAModel struct UsesInstanceCounting {
        private(set) var value = 3
        @Action mutating func Stay() { #when(value == 3) }
        @Invariant var CountsDown: Bool {
          let \(occupied) = 99
          return \(namespace).\(name)(value) == 3 && \(occupied) == 99
        }
      }
      """, declaration: "UsesInstanceCounting")
    let helper = (namespace == "WF_Math" ? "_WF_Math" : namespace) + "_" + name
    #expect(turn.bundle.tla.contains("RECURSIVE \(helper)(_)\n"))
    #expect(try turn.definition(helper).contains("THEN \(helper)(number - 1) ELSE Assert(FALSE"))
    #expect(try turn.definition("CountsDown") == "LET \(occupied) == 99 IN \(helper)(value) = 3 /\\ \(occupied) = 99")
  }

  @Test("a library may be checked but cannot be selected as a model")
  func libraryRootIsRefused() throws {
    let source = """
      @TLALibrary enum Folds {
        static func plus(_ x: Int, _ y: Int) -> Int { x + y }
      }
      """
    let input = Gate.check(source: source, file: "Folds.swift")
    try #require(input.diagnostics.isEmpty, "\(input.diagnostics)")
    #expect(input.models.isEmpty)
    #expect(throws: EvidenceFormatError.invalidField(record: "Folds", field: "expected one checked model")) {
      try CheckedGraphSpecification(result: input, declaration: "Folds")
    }
  }

  @Test("a root whose only behaviour is an assumption still exports")
  func assumptionRootExports() throws {
    let turn = try CheckedTurn(source: """
      @TLAModel struct AssumptionOnly { @Assumption var valid: Bool { 1 == 1 } }
      """, declaration: "AssumptionOnly")
    #expect(try turn.definition("valid") == "1 = 1")
    #expect(turn.bundle.tla.contains("\nASSUME valid\n"))
    #expect(!turn.bundle.tla.contains("\nNext =="))
  }

  @Test("a compiled bundle's identity covers its root module when it imports nothing")
  func identityCoversTheRoot() throws {
    func identity(_ claim: String) throws -> CompilationIdentity? {
      let result = Gate.check(source: "@TLAModel struct Root { @Assumption var valid: Bool { \(claim) } }", file: "Root.swift")
      try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
      let module = try #require(result.models.first).exported()
      let bundle = try module.comparisonBundle(checking: [], checkDeadlock: false, identity: CompilationIdentity(value: "native"))
      try #require(bundle.imports.isEmpty)
      guard case .compiled(let identity, _, _) = bundle.provenance else { return nil }
      return identity
    }
    let one = try #require(try identity("1 == 1"))
    #expect(one != CompilationIdentity(value: "native"))
    #expect(try identity("2 == 2") != one)
    #expect(try identity("1 == 1") == one)
  }
}
