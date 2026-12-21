import SwiftTLAExport
import SwiftTLAGateCore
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

  private func configuredCounter(_ value: Int) throws -> CheckedGraphSpecification {
    let source = """
      @TLAModel struct Config {
        @TLAName("N") let n: Int
        private(set) var x = 0
        @Assumption var enough: Bool { n >= 1 }
        @Action mutating func inc() throws {
          try #when(x < 3)
          x += 1
        }
      }
      """
    let result = Gate.check(source: source, file: "Config.swift", values: ["n": String(value)])
    return try CheckedGraphSpecification(result: result, declaration: "Config")
  }

  @Test func constantsAndAssume() throws {
    let tla = try configuredCounter(10).tlaBundle.tla
    #expect(tla.contains("CONSTANT N\n"))
    #expect(tla.contains("enough == N >= 1"))
    #expect(tla.contains("ASSUME enough"))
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
    #expect(try configuredCounter(3).tlaBundle.cfg.contains("CONSTANT N = 3"))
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
    let tla = try renderedCounter(action: "inc", declarations: """
      @TLAName("Min") private func minimum(_ m: Int, _ n: Int) -> Int { m < n ? m : n }
      @Invariant var Smallest: Bool { minimum(1, 2) == 1 }
      """).tlaBundle.tla
    #expect(tla.contains("Min(m, n) == IF m < n THEN m ELSE n"))
    #expect(tla.contains("Smallest == Min(1, 2) = 1"))
  }

  @Test("the exported EXTENDS list preserves an explicitly requested standard module", arguments: [false, true])
  func extendsNaturals(explicit: Bool) throws {
    let enabled = try #require(TLAName("enabled"))
    let naturals = try #require(TLAName("Naturals"))
    let name = try #require(TLAName("Test"))
    let action = try #require(TLAName("Enable"))
    let module = TLAModule(name: name, extending: explicit ? [naturals] : [], [
      .variables([enabled]), .define(action, as: .infix(.equal, .prime(.name(enabled)), .bool(true)))
    ])
    let headers = module.text.split(separator: "\n").filter { $0.hasPrefix("EXTENDS ") }
    #expect(headers == (explicit ? ["EXTENDS Naturals"] : []))
    #expect(module.text.contains("Enable == enabled' = TRUE"))
  }
}
