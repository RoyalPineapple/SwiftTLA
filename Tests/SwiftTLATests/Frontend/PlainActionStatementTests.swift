import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

/// A step body written in plain Swift statements (`require`, `=`, `let x = oneOf(s)`, `if`, `switch`) reads as the
/// same step as its builder spelling: each statement names an existing algorithm statement, so the TLA+ export and
/// the generated machine are the same text. The builder spelling is the independent witness of the meaning.
@Suite("Plain Swift statements in a step mean what their builder spelling means")
struct PlainActionStatementTests {
    private static func model(_ body: String) -> String {
        """
        @TLAModel
        struct StatementProbe {
            enum Phase: String, CaseIterable, Sendable {
                case idle, busy, done
            }
            struct Point: Hashable, Sendable {
                var x: Int
                var y: Int
            }

            var n: Int = 0
            var phase: Phase = .idle
            var seen: Set<Int> = []
            var counts: [Int: Int] = [1: 0, 2: 0]
            var cells: [Int] = [0, 0]
            var point: Point = Point(x: 0, y: 0)
            var points: [Point] = [Point(x: 0, y: 0)]

            @Action("step") mutating func step() {
        \(body)
            }
        }
        """
    }

    private static func outputs(_ body: String) throws -> [String] {
        let model = try CompiledModel(source: model(body), declarationNamed: "StatementProbe")
        let rendered = try model.render()
        return [rendered.tlaBundle.tla, rendered.tlaBundle.cfg,
                try model.nativeMembers().map(\.description).joined(separator: "\n")]
    }

    @Test("each plain statement compiles to its builder statement", arguments: [
        ("Guard(n < 3)\nn.set(n + 1)", "require(n < 3)\nn = n + 1"),
        ("Assign(phase, to: Phase.busy)", "phase = Phase.busy"),
        ("counts[2].set(n)\ncells[1].set(5)", "counts[2] = n\ncells[1] = 5"),
        ("point.x.set(3)\npoints[0].y.set(4)", "point.x = 3\npoints[0].y = 4"),
        ("n.set(n + 2)\nseen.insert(n)", "n += 2\nseen.insert(n)"),
        ("""
         With(SetExpr<Int>.literal(1, 2)) { first in
             With(SetExpr<Int>.literal(3, 4)) { second in
                 n.set(first + second)
             }
         }
         """, """
         let first = oneOf(SetExpr<Int>.literal(1, 2))
         let second = oneOf(SetExpr<Int>.literal(3, 4))
         n = first + second
         """),
        // The explicit set keeps the builder reference on the same constant-domain representation as oneOf.
        ("""
         seen.insert(1)
         With(Set(Phase.all)) { next in
             phase.set(next)
         }
         """, """
         seen.insert(1)
         let next = oneOf(Phase.all)
         phase = next
         """),
        ("""
         If(phase == Phase.idle) {
             phase.set(Phase.busy)
         }.ElseIf(phase == Phase.busy) {
             phase.set(Phase.done)
         } else: {
             n.set(0)
         }
         """, """
         if phase == Phase.idle {
             phase = Phase.busy
         } else if phase == Phase.busy {
             phase = Phase.done
         } else {
             n = 0
         }
         """),
        ("If(n > 0) { n.set(0) }", "if n > 0 { n = 0 }"),
        ("""
         If(phase == Phase.idle || phase == Phase.busy) {
             n.set(1)
         } else: {
             n.set(2)
         }
         """, """
         switch phase {
         case .idle, .busy:
             n = 1
         default:
             n = 2
         }
         """),
        ("""
         If(phase == Phase.idle) {
             n.set(1)
         }.ElseIf(phase == Phase.busy) {
         }.ElseIf(phase == Phase.done) {
             Guard(n < 2)
         }
         """, """
         switch phase {
         case .idle: n = 1
         case .busy: break
         case .done: require(n < 2)
         }
         """)
    ])
    func plainStatementsMatchBuilder(builder: String, plain: String) throws {
        #expect(try Self.outputs(plain) == Self.outputs(builder))
    }

    @Test("An explicit self-addition retains the compound assignment's compile-only operand check")
    func additionWitness() throws {
        let expanded = try Self.outputs("n = n + 2\nseen.insert(n)")
        let compound = try Self.outputs("n += 2\nseen.insert(n)")
        #expect(expanded == compound)
        #expect(expanded.last?.contains("SwiftTLA._checkModelIntegerAddition(") == true)
    }

    @Test("a statement that is not one atomic step is rejected with its reason", arguments: [
        ("for value in [1, 2] { n = value }", "has no loop"),
        ("while n < 3 { n += 1 }", "has no loop"),
        ("var k = n\nk = 2\nn = k", "has no mutable local"),
        ("self.reset()", "cannot call 'reset'"),
        ("reset(n)", "cannot call 'reset'")
    ])
    func rejectsStatement(body: String, reason: String) {
        do {
            _ = try Self.outputs(body)
            Issue.record("Compiled: \(body)")
        } catch {
            #expect(String(describing: error).contains(reason))
        }
    }

    @Test("a switch statement over an enum with payloads tests the tag and binds the payload values it names")
    func payloadSwitch() throws {
        let source = """
            @TLAModel
            struct EventProbe {
                enum Event: Hashable, Sendable {
                    case none
                    case named(label: String, count: Int)
                }

                var event: Event = .none

                @Action("start") mutating func start() throws {
                    switch event {
                    case .none: event = .named(label: "go", count: 1)
                    case .named: try require(false)
                    }
                }

                @Action("repeatLast") mutating func repeatLast() throws {
                    switch event {
                    case .none:
                        try require(false)
                    case .named(_, let times):
                        try require(times < 3)
                        event = .named(label: "go", count: times + 1)
                    }
                }
            }
            """
        let model = try CompiledModel(source: source, declarationNamed: "EventProbe")
        let tla = try model.render().tlaBundle.tla
        // A switch whose other arms are false is the tag test.
        let isNone = #"((event).tag = "none")"#
        let isNamed = #"((event).tag = "named")"#
        let start = try #require(tla.split(separator: "\n").first { $0.hasPrefix("start ==") })
        #expect(start.hasPrefix("start == (IF \(isNone) THEN ((LET __atomic_0 == [tag |-> \"named\", label |-> \"go\", count |-> 1]"))
        #expect(start.contains("ELSE ((IF \(isNamed) THEN (FALSE)"))
        let repeated = try #require(tla.split(separator: "\n").first { $0.hasPrefix("repeatLast ==") })
        // The one count of a `named` event, chosen from the singleton set the switch gives.
        #expect(repeated.contains(#"\E __atomic_0 \in (CASE (event).tag = "none" -> {} [] (event).tag = "named" -> (LET "#))
        #expect(repeated.contains("== (event).count IN {"))
        #expect(repeated.contains("((__atomic_0 < 3)) = TRUE"))
        #expect(!(try model.nativeMembers()).isEmpty)
    }
}
