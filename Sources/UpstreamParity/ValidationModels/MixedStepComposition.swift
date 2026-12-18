import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct MixedStepComposition {
    package enum Process: String, FiniteTLAValueDomain { case only }

    private static let processes = Set([Process.only])

    private(set) package var value = 0
    @Control private(set) var advanced: [Process: Bool]

    init() {
        advanced = Dictionary(uniqueKeysWithValues: Self.processes.map { process in (process, false) })
    }

    @SwiftTLAMacros.Process("Advance")
    private static func advancing(@In(Set<Process>([.only])) process: Process) async throws {
        while true { try await advance(process) }
    }

    @TLAName("advance") private mutating func advance(_ process: Process) throws {
        try require(value < 2)
        if advanced[process]! {
            value = 2
        } else {
            value = 1
        }
        advanced[process] = true
    }

    @Action("reset") mutating func reset() throws {
        try require(value == 1)
        value = 0
    }

    package static func scenarios() -> [Machine.ValidationScenario] {
        [.run("Complete", checking: [], deadlock: .violated)]
    }
}
