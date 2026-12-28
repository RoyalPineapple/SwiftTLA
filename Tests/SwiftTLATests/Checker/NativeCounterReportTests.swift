import Foundation
@_spi(Checking) import SwiftTLA
import Testing

struct NativeCounterReportTests {
    @Test("tightening the counter guard preserves safety while making AtLimit unreachable")
    func offByOneGuard() throws {
        let root = packageRoot()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift"), encoding: .utf8)
        let guardSource = "#when(value < limit)"
        try #require(source.components(separatedBy: guardSource).count == 2)
        let mutant = source.replacingOccurrences(of: guardSource, with: "#when(value < limit - 1)")
        let client = try runExternalGeneratedConsumer("@_spi(Checking) import SwiftTLA\n" + mutant + "\n" + #"""
        @main struct Client {
            static func main() throws {
                let machine = try ConfiguredCounter.Machine.makeMachine(configuration: .init(limit: 2, stopAtLimit: true))
                precondition(ConfiguredCounter.Machine.authoredBranchLocations.isEmpty)
                var yields: [NativeBranchYield] = []
                try machine.visitOutcomes(for: nil) { outcome in
                    if case .step(let move) = outcome, let branch = move.branch { yields.append(branch) }
                    return true
                }
                let step = try machine.successors()
                precondition(step.count == 1 && step[0].action == .advance(process: .only), "Expected one complete counter successor")
                precondition(yields == [.init(arm: nil)], "Expected one successful yield without an authored arm, got \(yields)")
                var committed = machine
                do {
                    try committed.send(.advance(process: .only))
                    fatalError("A process turn is not a public input")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                precondition(committed.snapshot == machine.snapshot)
                try committed.step(.advance(process: .only))
                precondition(committed.snapshot == step[0].machine.snapshot)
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
