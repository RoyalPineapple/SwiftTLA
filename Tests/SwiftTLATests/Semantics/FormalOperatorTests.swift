@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

@Suite("Formal operators")
struct FormalOperatorTests {
  @Test("a nullary formal operator uses standard TLA+ syntax")
  func rendersNullaryFormalOperatorWithoutParentheses() throws {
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

  @Test("a helper that takes a closure exports legal operator names for itself and its parameter", arguments: [
    ("applyTwice", "operation"), ("Len", "operation"), ("Spec", "operation"),
    ("WF_step", "WF_operation"), ("SF_step", "SF_operation"), ("_1", "_2"), ("applyTwice", "IF"),
    ("TRUE", "TRUE"), ("FALSE", "FALSE"), ("BOOLEAN", "BOOLEAN"), ("STRING", "STRING")
  ])
  func appliesFormalOperatorAtTheTransitionBoundary(name: String, parameterName: String) throws {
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

  @Test("a linked library helper and its closure keep legal exported operator names",
    arguments: ["applyTwice", "Len", "Spec", "WF_step", "SF_step", "_1", "TRUE", "FALSE", "BOOLEAN", "STRING"])
  func resolvesImportedFormalOperators(name: String) throws {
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
