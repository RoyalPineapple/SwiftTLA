@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import Testing
@testable import UpstreamParity

private enum PartialFunctionKey: Int, CaseIterable, FiniteTLAValueDomain {
  case one = 1

  static let finiteValues: [Self] = [.one]
  static var defaultValue: Self { .one }
}

@Suite(.serialized) struct BoundVariableTests { @Test("Function literal with bound variable evaluates correctly")
  func functionLiteralWithBoundVar() throws {
    let p = Var<Int>("p")
    let domain = StateExpr.set([1, 2, 3])
    let fun = StateExpr.functionLiteral(p, in: domain, (p * 2).raw)
    let functionValue = try compiledValue(fun)
    guard case .function(let mapping) = functionValue else {
      #expect(Bool(false))
      return
    }
    #expect(mapping[.int(1)] == .int(2))
    #expect(mapping[.int(2)] == .int(4))
    #expect(mapping[.int(3)] == .int(6))
  }

  @Test("Function apply on constructed function")
  func functionApply() throws {
    let p = Var<Int>("p")
    let domain = StateExpr.set([1, 2])
    let fun = StateExpr.functionLiteral(p, in: domain, (p * 10).raw)
    let apply = StateExpr.functionApply(fun, .value(.int(2)))
    let appliedValue = try compiledValue(apply)
    #expect(appliedValue == .int(20))
  }

  @Test("Function EXCEPT updates a key")
  func functionExcept() throws {
    let p = Var<Int>("p")
    let domain = StateExpr.set([1, 2])
    let fun = StateExpr.functionLiteral(p, in: domain, (p * 10).raw)
    let updated = StateExpr.except(fun, .value(.int(1)), .value(.int(99)))
    let updatedFunction = try compiledValue(updated)
    guard case .function(let mapping) = updatedFunction else {
      #expect(Bool(false))
      return
    }
    #expect(mapping[.int(1)] == .int(99))
    #expect(mapping[.int(2)] == .int(20))
  }

  @Test("Function EXCEPT preserves its domain")
  func functionExceptPreservesDomain() throws {
    let p = Var<Int>("p")
    let function = StateExpr.functionLiteral(p, in: StateExpr.set([1]), (p * 10).raw)
    let updated = StateExpr.except(function, .int(2), .int(99))

    guard case .function(let mapping) = try compiledValue(updated) else {
      #expect(Bool(false))
      return
    }
    #expect(mapping == [.int(1): .int(10)])
  }

  @Test("Partial function override does not read its missing entry")
  func partialFunctionOverrideDoesNotReadMissingEntry() throws {
    let empty = StateExpr.value(.function([:]))
    let first = StateExpr.partialFunctionOverriding(empty, key: .int(1), value: .int(0))

    guard case .function(let mapping) = try compiledValue(first) else {
      #expect(Bool(false))
      return
    }
    #expect(mapping == [.int(1): .int(0)])
  }

  @Test("Partial function override preserves entries")
  func partialFunctionOverridePreservesEntries() throws {
    let empty = StateExpr.value(.function([:]))
    let first = StateExpr.partialFunctionOverriding(empty, key: .int(1), value: .int(0))
    let second = StateExpr.partialFunctionOverriding(first, key: .int(2), value: .int(1))

    guard case .function(let mapping) = try compiledValue(second) else {
      #expect(Bool(false))
      return
    }
    #expect(mapping == [.int(1): .int(0), .int(2): .int(1)])
  }

  @Test("Partial function override renders a domain-preserving conditional")
  func partialFunctionOverrideRendersConditional() throws {
    let rendered = try CheckedGraphSpecification(source: """
      @TLAModel struct Update {
        private(set) var entries: [Int: Int] = [2: 5]
        var update: [Int: Int] {
          Dictionary(uniqueKeysWithValues: Set(entries.keys).union([1]).map { key in
            (key, key == 1 ? 0 : entries[key]!)
          })
        }
        @Invariant var Updated: Bool { update[1] == 0 }
      }
      """, file: "Update.swift", declaration: "Update").tlaBundle.tla
    #expect(rendered.contains(#"update == [key \in DOMAIN entries \union {1} |-> IF key = 1 THEN 0 ELSE entries[key]]"#))
    #expect(rendered.contains(#"key = 1 \/ key \in DOMAIN entries"#))
  }

  @Test("Partial function override avoids free names")
  func partialFunctionOverrideAvoidsCapture() {
    let function = Expr<PartialFunction<PartialFunctionKey, Int>>(.variable("entries"))
    let probe = function.overriding(.one, with: 0)
    guard case .functionLiteral(_, let preferred, _) = probe.raw else {
      #expect(Bool(false))
      return
    }
    let key = Expr<PartialFunctionKey>(.variable(preferred))
    let value = Expr<Int>(.variable(preferred))
    let override = function.overriding(key, with: value)

    guard case .functionLiteral(_, let binder, _) = override.raw else {
      #expect(Bool(false))
      return
    }
    #expect(binder == "\(preferred)_1")
  }

  @Test("Nested EXCEPT chains correctly")
  func nestedExcept() throws {
    let p = Var<Int>("p")
    let domain = StateExpr.set([1, 2])
    let fun = StateExpr.functionLiteral(p, in: domain, p.stateExpr)
    let expr = StateExpr.except(
      StateExpr.except(fun, .value(.int(1)), .value(.int(10))),
      .value(.int(2)), .value(.int(20))
    )
    let nestedFunction = try compiledValue(expr)
    guard case .function(let mapping) = nestedFunction else {
      #expect(Bool(false))
      return
    }
    #expect(mapping[.int(1)] == .int(10))
    #expect(mapping[.int(2)] == .int(20))
  }

  @Test("FunctionApply with bound variable predicate evaluates")
  func forAllWithBoundVar() throws {
    let p = Var<Int>("p")
    let domain = StateExpr.set([1, 2, 3])
    let predicate = StateExpr.forAll(
      p, in: domain, StateExpr.greaterThan(p.stateExpr, StateExpr.value(.int(0))))
    #expect(try compiledValue(predicate) == .bool(true))
  }

  @Test("exists with bound variable finds matching element")
  func existsWithBoundVar() throws {
    let p = Var<Int>("p")
    let domain = StateExpr.set([1, 2, 3])
    let predicate = StateExpr.exists(
      p, in: domain, StateExpr.equal(p.stateExpr, StateExpr.value(.int(2))))
    #expect(try compiledValue(predicate) == .bool(true))
  }

  @Test("Compiled function literals render with their canonical binder")
  func functionTLAOutput() throws {
    let tla = try CheckedGraphSpecification(source: """
      @TLAModel struct FunctionLiteral {
        private(set) var x = 0
        @TLAName("Double") var twice: [Int: Int] {
          Dictionary(uniqueKeysWithValues: Set([1, 2]).map { p in (p, p * 10) })
        }
        @Invariant var Doubled: Bool { twice == twice }
      }
      """, file: "FunctionLiteral.swift", declaration: "FunctionLiteral").tlaBundle.tla
    #expect(tla.contains(#"Double == [p \in {1, 2} |-> p * 10]"#))
    #expect(tla.contains("Doubled == Double = Double"))
  }
}
