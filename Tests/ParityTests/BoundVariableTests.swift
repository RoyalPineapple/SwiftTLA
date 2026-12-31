@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(.serialized) struct BoundVariableTests {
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
