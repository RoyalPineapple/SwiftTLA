import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LoopBell {
    @Outputs enum Output: Hashable, Sendable { case ding }
    private(set) var ringing = false

    @Action mutating func start() { ringing = true }

    @Process private static func run() async throws {
        while true { try await ring() }
    }

    @Step private mutating func ring() throws {
        try #when(ringing)
        outputs.ding()
    }
}

@TLAModel
struct LoopListener {
    @Owned private(set) var bell = LoopBell()
    @Outputs enum Output: Hashable, Sendable { case heard }
    private(set) var forwarding = false
    private(set) var recording = false
    private(set) var heard = false
    private(set) var accepted = false

    @Action mutating func start(forward: Bool, record: Bool) {
        forwarding = forward
        recording = record
        bell.start()
    }

    @Action mutating func accept() { accepted = true }

    @Outputs(of: \Self.bell)
    private mutating func receive(_ output: LoopBell.Output) {
        switch output {
        case .ding:
            if forwarding { outputs.heard() }
            if recording { heard = true }
        }
    }
}
