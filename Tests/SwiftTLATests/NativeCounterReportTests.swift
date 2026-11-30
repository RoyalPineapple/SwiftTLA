import Foundation
import Testing

struct NativeCounterReportTests {
    @Test("tightening the counter guard preserves safety while making AtLimit unreachable")
    func offByOneGuard() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift"), encoding: .utf8)
        let guardSource = "when: value < limit)"
        try #require(source.components(separatedBy: guardSource).count == 2)
        let mutant = source.replacingOccurrences(of: guardSource, with: "when: value < limit - 1)")
        let client = try runExternalGeneratedConsumer(mutant + "\n" + #"""
        @main struct Client {
            static func main() throws {
                let machine = try ConfiguredCounter.makeMachine(configuration: .init(limit: 2, stopAtLimit: true))
                let report = try machine.checkReport(properties: [.Bounded, .AtLimit], checkDeadlock: false, maximumStates: 10)
                guard case .exhausted(let graph) = report.outcome, case .unreachable = report.goals[.AtLimit]
                    else { fatalError(report.description) }
                precondition(Set(graph.transitions.keys.map { $0.state.value }) == [0, 1])
                print(report)
            }
        }
        """#)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.contains("Bounded  HELD"))
        #expect(client.output.contains("AtLimit  UNREACHABLE"))
    }
}
