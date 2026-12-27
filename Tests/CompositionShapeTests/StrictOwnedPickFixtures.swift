import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StrictPickBell {
    @Outputs enum Output: Hashable, Sendable { case signal(value: Bool) }
    private(set) var armed = false

    @Action mutating func arm() { armed = true }

    @Process private static func run() async throws {
        while true { try await offer() }
    }

    @Step private mutating func offer() throws {
        try #when(armed)
        let value = try #oneOf([false, true])
        outputs.signal(value: value)
    }
}

@TLAModel
struct StrictPickRoom {
    @Owned private(set) var bell = StrictPickBell()
    private(set) var heard = false
    private(set) var accepted = false

    @Action mutating func start() { bell.arm() }
    @Action mutating func accept() { accepted = true }

    @Outputs(of: \Self.bell)
    private mutating func receive(_ event: StrictPickBell.Output) {
        switch event {
        case .signal(let value):
            if value { heard = true }
        }
    }
}
