import SwiftTLAExport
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

            private(set) var n: Int = 0
            private(set) var phase: Phase = .idle
            private(set) var seen: Set<Int> = []
            private(set) var counts: [Int: Int] = [1: 0, 2: 0]
            private(set) var cells: [Int] = [0, 0]
            private(set) var point: Point = Point(x: 0, y: 0)
            private(set) var points: [Point] = [Point(x: 0, y: 0)]

            @Action mutating func step() {
        \(body)
            }
        }
        """
    }

    private static func outputs(_ body: String) throws -> [String] {
        let text = model(body)
        let model = try CompiledModel(source: text, declarationNamed: "StatementProbe")
        let module = try checkedModel(source: text, declaration: "StatementProbe").exported()
        return [module.tla, module.configuration,
                try model.nativeMembers().map(\.description).joined(separator: "\n")]
    }

    @Test("An explicit self-addition compiles as the compound assignment does")
    func additionWitness() throws {
        let expanded = try Self.outputs("n = n + 2\nseen.insert(n)")
        let compound = try Self.outputs("n += 2\nseen.insert(n)")
        #expect(expanded == compound)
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

                private(set) var event: Event = .none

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
        let tla = try checkedModel(source: source, declaration: "EventProbe").exported().tla
        let start = try #require(tla.split(separator: "\n").first { $0.hasPrefix("start ==") })
        let named = #"[tag |-> "named", label |-> "go", count |-> 1]"#
        #expect(start == #"start == IF event.tag = "none" THEN event' = \#(named) ELSE FALSE /\ UNCHANGED event"#)
        let repeated = try #require(tla.split(separator: "\n").first { $0.hasPrefix("repeatLast ==") })
        #expect(repeated.hasPrefix(#"repeatLast == IF event.tag = "none" THEN FALSE /\ UNCHANGED event ELSE LET times == event.count IN "#))
        #expect(repeated.hasSuffix(#"times < 3 /\ event' = [tag |-> "named", label |-> "go", count |-> times + 1]"#))
        #expect(tla.contains(#"repeatLast_defined == event.tag = "none" \/ event.tag = "named""#))
        #expect(!(try model.nativeMembers()).isEmpty)
    }
}
