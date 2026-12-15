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
        enum StatementProbe {
            enum Phase: String, CaseIterable, Sendable {
                case idle, busy, done
            }
            struct Point: Hashable, Sendable {
                var x: Int
                var y: Int
            }
            struct State {
                var n = 0
                var phase: Phase = Phase.idle
                var seen: Set<Int> = []
                var counts: [Int: Int] = [1: 0, 2: 0]
                var cells: [Int] = [0, 0]
                var point: Point = Point(x: 0, y: 0)
                var points: [Point] = [Point(x: 0, y: 0)]
            }
            enum Action: String, CaseIterable, Sendable { case step }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "StatementProbe") { state in
                    Do(Action.step) {
        \(body)
                    }
                }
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
        ("Guard(state.n < 3)\nstate.n.set(state.n + 1)", "require(state.n < 3)\nstate.n = state.n + 1"),
        ("Assign(state.phase, to: Phase.busy)", "state.phase = Phase.busy"),
        ("state.counts[2].set(state.n)\nstate.cells[1].set(5)", "state.counts[2] = state.n\nstate.cells[1] = 5"),
        ("state.point.x.set(3)\nstate.points[0].y.set(4)", "state.point.x = 3\nstate.points[0].y = 4"),
        ("state.n.set(state.n + 2)\nstate.seen.insert(state.n)", "state.n += 2\nstate.seen.insert(state.n)"),
        ("""
         With(SetExpr<Int>.literal(1, 2)) { first in
             With(SetExpr<Int>.literal(3, 4)) { second in
                 state.n.set(first + second)
             }
         }
         """, """
         let first = oneOf(SetExpr<Int>.literal(1, 2))
         let second = oneOf(SetExpr<Int>.literal(3, 4))
         state.n = first + second
         """),
        ("""
         state.seen.insert(1)
         With(Phase.all) { next in
             state.phase.set(next)
         }
         """, """
         state.seen.insert(1)
         let next = oneOf(Phase.all)
         state.phase = next
         """),
        ("""
         If(state.phase == Phase.idle) {
             state.phase.set(Phase.busy)
         }.ElseIf(state.phase == Phase.busy) {
             state.phase.set(Phase.done)
         } else: {
             state.n.set(0)
         }
         """, """
         if state.phase == Phase.idle {
             state.phase = Phase.busy
         } else if state.phase == Phase.busy {
             state.phase = Phase.done
         } else {
             state.n = 0
         }
         """),
        ("If(state.n > 0) { state.n.set(0) }", "if state.n > 0 { state.n = 0 }"),
        ("""
         If(state.phase == Phase.idle || state.phase == Phase.busy) {
             state.n.set(1)
         } else: {
             state.n.set(2)
         }
         """, """
         switch state.phase {
         case .idle, .busy:
             state.n = 1
         default:
             state.n = 2
         }
         """),
        ("""
         If(state.phase == Phase.idle) {
             state.n.set(1)
         }.ElseIf(state.phase == Phase.busy) {
         }.ElseIf(state.phase == Phase.done) {
             Guard(state.n < 2)
         }
         """, """
         switch state.phase {
         case .idle: state.n = 1
         case .busy: break
         case .done: require(state.n < 2)
         }
         """)
    ])
    func plainStatementsMatchBuilder(builder: String, plain: String) throws {
        #expect(try Self.outputs(plain) == Self.outputs(builder))
    }

    @Test("a statement that is not one atomic step is rejected with its reason", arguments: [
        ("for value in [1, 2] { state.n = value }", "has no loop"),
        ("while state.n < 3 { state.n += 1 }", "has no loop"),
        ("var k = state.n\nk = 2\nstate.n = k", "has no mutable local"),
        ("self.reset()", "cannot call 'reset'"),
        ("reset(state.n)", "cannot call 'reset'")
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
            enum EventProbe {
                enum Event: Hashable, Sendable {
                    case none
                    case named(label: String, count: Int)
                }
                struct State {
                    var event: Event = .none
                }
                enum Action: String, CaseIterable, Sendable { case start, repeatLast }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self, named: "EventProbe") { state in
                        Do(Action.start) {
                            switch state.event {
                            case .none: state.event = .named(label: "go", count: 1)
                            case .named: require(false)
                            }
                        }
                        Do(Action.repeatLast) {
                            switch state.event {
                            case .none:
                                require(false)
                            case .named(_, let times):
                                require(times < 3)
                                state.event = .named(label: "go", count: times + 1)
                            }
                        }
                    }
                }
            }
            """
        let model = try CompiledModel(source: source, declarationNamed: "EventProbe")
        let tla = try model.render().tlaBundle.tla
        let isNone = #"(CASE (event).tag = "none" -> TRUE [] (event).tag = "named" -> FALSE)"#
        let isNamed = #"(CASE (event).tag = "none" -> FALSE [] (event).tag = "named" -> TRUE)"#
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
