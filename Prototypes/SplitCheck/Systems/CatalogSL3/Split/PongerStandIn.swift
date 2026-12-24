// Written by hand by DESIGN.md's rules from Ponger in PingPong.swift.
//   dropped stopped, heardBye: neither leaves in an output (both only steer control flow and guards).
//   PingPong.swift ping(): `if !stopped {` -> `if try #oneOf([true, false]) {`.
//   PingPong.swift bye(): `heardBye = true` removed.
//   PingPong.swift stop(): `try #when(heardBye && !stopped)` -> both conjuncts dropped; `stopped = true` removed;
//     R4: `@Unfair`.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PongerStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case ping
        case bye
    }

    @Action mutating func ping() throws {
        if try #oneOf([true, false]) { // PingPong.swift ping() original: !stopped
            outputs.ping()
        }
    }

    @Action mutating func bye() {
    }

    @Process private static func run() async throws {
        try await stop()
    }

    @Unfair @Step private mutating func stop() throws {
        // PingPong.swift stop() original: try #when(heardBye && !stopped)
        outputs.bye()
    }
}
