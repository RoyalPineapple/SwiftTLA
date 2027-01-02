import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(.serialized) struct VariableOperatorTests {
  private func definition(_ expression: String, as type: String) throws -> String {
    let source = """
      @TLAModel struct StateExpressionRendering {
        private(set) var x = 0
        private(set) var a = 0
        private(set) var b = 0
        private(set) var s = ""
        @Action mutating func Tick() {}
        var Rendered: \(type) { \(expression) }
        @Invariant var UsesRendered: Bool { Rendered == Rendered }
      }
      """
    let output = try CheckedGraphSpecification(source: source, file: "Expression.swift", declaration: "StateExpressionRendering")
    let rows = output.tlaBundle.tla.split(separator: "\n")
    let definition = try #require(rows.first { $0.hasPrefix("Rendered == ") })
    return String(definition.dropFirst("Rendered == ".count))
  }

  @Test("Arithmetic", arguments: [("+", 3), ("-", 1), ("*", 2)])
  func arithmetic(_ op: String, _ val: Int) throws {
    #expect(try definition("x \(op) \(val)", as: "Int") == "x \(op) \(val)")
  }

  @Test(
    "Comparison matrix",
    arguments: [
      ("==", 0, "x = 0"), ("==", 1, "x = 1"), ("!=", 0, "x /= 0"),
      ("<", 5, "x < 5"), ("<=", 5, "x <= 5"), (">", 0, "x > 0"), (">=", 1, "x >= 1")
    ])
  func comparison(_ op: String, _ val: Int, _ expected: String) throws {
    #expect(try definition("x \(op) \(val)", as: "Bool") == expected)
  }

  @Test("State expressions retain their formal operands", arguments: [
    ("42", "Int", "42"),
    ("true", "Bool", "TRUE"),
    (#""hi""#, "String", #""hi""#),
    ("x", "Int", "x"),
    ("1 + 2", "Int", "1 + 2"),
    ("5 - 3", "Int", "5 - 3"),
    ("2 * 3", "Int", "2 * 3"),
    ("7 % 3", "Int", "SwiftRem(7, 3)"),
    ("-1", "Int", "-1"),
    ("1 == 1", "Bool", "1 = 1"),
    ("1 != 2", "Bool", "1 /= 2"),
    ("1 < 2", "Bool", "1 < 2"),
    ("2 > 1", "Bool", "2 > 1"),
    ("Set([1, 2])", "Set<Int>", "{1, 2}"),
    ("Set([1, 2]).contains(1)", "Bool", #"1 \in {1, 2}"#),
    ("[1, 2]", "[Int]", "<<1, 2>>"),
    ("true ? 1 : 2", "Int", "IF TRUE THEN 1 ELSE 2"),
    ("isEnabled(.action(.Tick))", "Bool", "ENABLED Tick"),
    ("a == b", "Bool", "a = b"),
    ("a != b", "Bool", "a /= b"),
    ("a < b", "Bool", "a < b"),
    ("-x", "Int", "-x"),
    (#"s == "right""#, "Bool", #"s = "right""#)
  ])
  func stateExprMatrix(_ source: String, _ type: String, _ expected: String) throws {
    #expect(try definition(source, as: type) == expected)
  }

  @Test func assignmentAndWhen() throws {
    let module = try CheckedGraphSpecification(source: """
      @TLAModel struct Actions {
        private(set) var x = 0
        @Action mutating func assign() { x = 1 }
        @Action mutating func guarded() throws { try #when(x == 0); x = 1 }
        @Action mutating func stay() {}
      }
      """, file: "Actions.swift", declaration: "Actions").tlaBundle.tla
    #expect(module.contains("assign == x' = 1"))
    #expect(module.contains("guarded ==\n    /\\ x = 0\n    /\\ x' = 1"))
    #expect(module.contains("stay == UNCHANGED x"))
  }
}
