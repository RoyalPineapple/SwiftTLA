import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct MixedStepComposition {
    package enum Process: String, FiniteTLAValueDomain { case only }

    private static let processes = Set([Process.only])

    private(set) package var value = 0
    private(set) var advanced: [Process: Bool]

    init() {
        advanced = Dictionary(uniqueKeysWithValues: Self.processes.map { process in (process, false) })
    }

    @TLAName("Advance") @SwiftTLAMacros.Process
    private static func advancing(@In(Set<Process>([.only])) process: Process) async throws {
        while true { try await advance(process) }
    }

    @TLAName("advance") @Step private mutating func advance(_ process: Process) throws {
        try #when(value < 2)
        if advanced[process]! {
            value = 2
        } else {
            value = 1
        }
        advanced[process] = true
    }

    @Action mutating func reset() throws {
        try #when(value == 1)
        value = 0
    }
}

extension MixedStepComposition {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("Complete", checking: [], deadlock: .violated)]
    }
}
