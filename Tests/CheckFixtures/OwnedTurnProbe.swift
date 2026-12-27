import SwiftTLA
import SwiftTLAMacros

/// The observer deliberately makes a false claim about the unchanged subject's public batch.
@TLAModel
struct OwnedTurnProbe {
    @Owned private(set) var outer = Outer()
    private(set) var batch: [Int] = []

    @Action mutating func start() throws { try outer.start() }

    @Action mutating func reset() throws {
        try outer.reset()
        batch = []
    }

    @Outputs(of: \Self.outer)
    private mutating func receive(_ event: Outer.Output) {
        switch event {
        case .first: batch.append(1)
        case .second: batch.append(2)
        }
    }

    @Invariant var atMostOne: Bool { batch.count <= 1 }
}
