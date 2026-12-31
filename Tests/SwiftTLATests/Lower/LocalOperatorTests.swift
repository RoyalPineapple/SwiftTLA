@testable import SwiftTLACompiler
import Testing
@testable import SwiftTLA

import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
@testable import UpstreamParity

@Suite("Local TLA+ operators")
struct LocalOperatorTests {
  @Test("an unbounded recursive helper runs in the generated checker and exports as a recursive operator")
  func generatedUnboundedLocalRecursion() throws {
    let scenario = try #require(UnboundedLocalRecursionFixture.scenarios().first)
    #expect(try scenario.evaluateAssumptions().satisfied)
    let rendered = try checkedAssumptions(scenario, in: "LocalOperatorFixtures.swift").tlaBundle.tla
    let declaration = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("RECURSIVE ") })
    let name = try #require(declaration.dropFirst("RECURSIVE ".count).split(separator: "(").first)
    #expect(rendered.contains("\(name)(number) =="))
    #expect(rendered.contains("\(name)(4) = 10"))
  }

  @Test("A local operator has one scoped definition and the call uses that definition")
  func emitsScopedOperator() throws {
    let checked = try checkedModel(source: """
      @TLAModel struct LocalOperatorSource {
        private(set) var source = 0
        var Answer: Int {
          func AddOne(_ number: Int) -> Int { number + 1 }
          return AddOne(41)
        }
        @Invariant var correct: Bool { Answer == 42 }
      }
      """, declaration: "LocalOperatorSource")
    let rendered = try checked.exported().tla
    #expect(rendered.contains("Answer_AddOne(number) == number + 1"))
    #expect(!rendered.contains("RECURSIVE Answer_AddOne"))
    #expect(rendered.contains("Answer == Answer_AddOne(41)"))
  }
}
