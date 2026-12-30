import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct RecordFieldAssignmentTests {
    @Test("Swift refuses a record field write of the wrong type, to a missing field, or through an expression")
    func rejectsBadWrites() throws {
        // A bad model would fail the gate before Swift sees the write. Use its real checked packet
        // in a client so the compiler must diagnose each assignment on its own line.
        let fixture = "RecordFieldAssignmentFixtures.swift"
        let model = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let writes = [
            ("packet.count = true", "cannot assign value of type 'Bool' to type 'Int'"),
            ("packet.ready = packet.count", "cannot assign value of type 'Int' to type 'Bool'"),
            ("packet.missing = 1", "has no member 'missing'"),
            ("packet.expr.count = 1", "has no member 'expr'")
        ]
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() {
                    var packet = RecordFieldAssignmentModel.Packet(count: 0, ready: false)
                    packet.count = 1
                    packet.ready = true
                    \(writes.map { $0.0 }.joined(separator: "\n        "))
                    print(packet)
                }
            }
            """
        let build = try runExternalGeneratedConsumer(files: [(fixture, model), ("Writes.swift", client)], run: false)
        try #require(build.status != 0, "\(build.output)")
        let errors = build.output.split(whereSeparator: \.isNewline).filter { $0.contains(": error:") }
        let lines = client.split(separator: "\n", omittingEmptySubsequences: false)
        for (write, reason) in writes {
            let line = try #require(lines.firstIndex { $0.contains(write) }) + 1
            #expect(errors.contains { $0.contains("Writes.swift:\(line):") && $0.contains(reason) }, "\(build.output)")
        }
    }

    @Test("nested record projections use declared Swift field types at the formal boundary")
    func convertsNestedRecord() {
        typealias Envelope = RecordFieldAssignmentModel.Envelope
        let value = Envelope(packet: .init(count: 2, ready: true), untouched: 7)
        #expect(Envelope(formalValue: value.tlaValue) == value)
        #expect(Envelope.defaultValue == .init(packet: .init(count: 0, ready: false), untouched: 0))
        #expect(Envelope.formalValueShape == .record([
            .init(name: "packet", shape: .record([
                .init(name: "count", shape: .integer), .init(name: "ready", shape: .boolean)
            ])),
            .init(name: "untouched", shape: .integer)
        ]))
        #expect(Envelope(formalValue: .record([
            "packet": .record(["count": .bool(true), "ready": .bool(true)]), "untouched": .int(7)
        ])) == nil)
    }

    @Test("nested record writes compose in order without changing saved values or sibling fields")
    func updatesNestedFields() throws {
        var machine = try RecordFieldAssignmentModel(configuredWith: .init())
        let transitionBefore = machine
        try machine.send(.advance)
        #expect(transitionBefore.envelope.packet == .init(count: 0, ready: false))
        #expect(machine.envelope.packet == .init(count: 2, ready: true))
        #expect(machine.envelope.untouched == 7)
        #expect(machine.savedCount == 0)

        let graph = try ReachabilityGraph(initialMachines: RecordFieldAssignmentModel.initialMachines(), maximumStates: 3)
        // The independent step stays enabled: its second firing saves the new count.
        #expect(graph.transitions.count == 3)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.values.flatMap { $0 }.contains { $0.target == machine.snapshot })

        let rendered = try CheckedTurn(machine: RecordFieldAssignmentModel.self, in: "RecordFieldAssignmentFixtures.swift")
        #expect(rendered.bundle.tla.contains("EXCEPT"))
    }
}
