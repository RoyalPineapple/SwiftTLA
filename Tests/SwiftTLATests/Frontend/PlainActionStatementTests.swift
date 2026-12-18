import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

/// A step body written in plain Swift statements (`#when`, `=`, `let x = #oneOf(s)`, `if`, `switch`): each statement
/// names an existing algorithm statement, and a statement that is not one atomic step is rejected.
@Suite("Plain Swift statements in a step")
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

            @Action mutating func step() {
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

                @Action mutating func start() throws {
                    switch event {
                    case .none: event = .named(label: "go", count: 1)
                    case .named: try #when(false)
                    }
                }

                @Action mutating func repeatLast() throws {
                    switch event {
                    case .none:
                        try #when(false)
                    case .named(_, let times):
                        try #when(times < 3)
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
