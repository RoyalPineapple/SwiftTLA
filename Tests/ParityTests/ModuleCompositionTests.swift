@testable import SwiftTLACompiler
@testable import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(.serialized) struct ModuleCompositionTests {
  private func renderedCounter(
    named name: String = "Test", action: String = "advance", bound: Int = 3, fair: Bool = false, declarations: String = ""
  ) throws -> any GraphSpecification {
    try CheckedGraphSpecification(source: """
      \(fair ? "@Fair" : "")
      @TLAName("\(name)") @TLAModel
      struct Counter {
        private(set) var x = 0

        @Action mutating func \(action)() throws {
          try #when(x < \(bound))
          x += 1
        }
        \(declarations)
      }
      """, file: "Counter.swift", declaration: "Counter")
  }

  @Test func constantsAndAssume() throws {
    let x = Var<Int>("x")
    let spec = TLASpec("Test") {
      Extends(.naturals)
      Constant("N", 10)
      Assume(StateExpr.greaterOrEqual(.variable("N"), .value(.int(1))))
      Variable(x, 0)
      Action("inc") { x.becomes(x + 1).when(x < 3) }
    }
    let tla = try spec.compile().productExport().tlaBundle.tla
    #expect(tla.contains("CONSTANTS N"))
    #expect(tla.contains("ASSUME"))
  }

  @Test func fairnessWF() throws {
    let tla = try renderedCounter(fair: true).tlaBundle.tla
    #expect(tla.contains("WF_x(Next)"))  // single var → no tuple brackets
  }

  @Test func generatedCfgReferencesNamedDefinitions() throws {
    let cfg = try renderedCounter(named: "Config", bound: 2, fair: true, declarations: """
      @TLAName("TypeOK") @Invariant var typeOK: Bool { x >= 0 }
      @Constraint var admitted: Bool { x <= 2 }
      """).tlaBundle.cfg
    #expect(cfg.contains("CONSTRAINT admitted"))
    #expect(!cfg.contains("CONSTRAINT ("))
    #expect(!cfg.contains("WF_"))
  }

  @Test func generatedCfgAssignsConstants() throws {
    let x = Var<Int>("x")
    let spec = TLASpec("ConstantsConfig") {
      Constant("N", 3)
      Variable(x, 0)
    }

    #expect(try spec.compile().productExport().tlaBundle.cfg.contains("CONSTANT N = 3"))
  }

  @Test func invariantOutput() throws {
    let safety = #"@TLAName("Safety") @Invariant var safety: Bool { x >= 0 }"#
    let bundle = try renderedCounter(action: "inc", declarations: safety).tlaBundle
    #expect(bundle.tla.split(separator: "\n").contains("Safety == x >= 0"))
    #expect(bundle.cfg.contains("INVARIANT Safety"))
    let wide = try renderedCounter(action: "inc", bound: Int(Int32.max) + 1, declarations: safety).tlaBundle
    #expect(wide.tla.split(separator: "\n").contains(
      #"Safety == __SwiftIntGreaterEqual(x, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 0>>)"#))
    #expect(wide.cfg.contains("INVARIANT Safety"))
  }

  @Test func definitionsOutput() throws {
    let x = Var<Int>("x")
    let spec = TLASpec("Test") {
      FormalDefinition("Min", parameters: [.value("m"), .value("n")],
        body: .ifThenElse(.lessThan(.variable("m"), .variable("n")), .variable("m"), .variable("n")))
      Variable(x, 0)
      Action("inc") { x.becomes(x + 1).when(x < 3) }
      Invariant("Smallest") {
        StateExpr.equal(.operatorApplication(.reference("Min", arity: 2), [.value(.int(1)), .value(.int(2))]), .int(1))
      }
    }
    let tla = try spec.compile().productExport().tlaBundle.tla
    #expect(tla.contains("Min(m, n) == (IF (m < n) THEN m ELSE n)"))
  }

  @Test("the exported EXTENDS list preserves an explicitly requested standard module", arguments: [false, true])
  func extendsNaturals(explicit: Bool) throws {
    let enabled = Var<Bool>("enabled")
    let spec = TLASpec("Test") {
      if explicit { Extends(.naturals) }
      Variable(enabled, false)
      Action("Enable") { enabled.becomes(true) }
    }
    let tla = try spec.compile().productExport().tlaBundle.tla
    let header = try #require(tla.split(separator: "\n").first { $0.hasPrefix("EXTENDS ") })
    let modules = header.dropFirst("EXTENDS ".count).split { $0 == "," || $0.isWhitespace }
    #expect(modules.filter { $0 == "Naturals" }.count == (explicit ? 1 : 0))
  }
}
