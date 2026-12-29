import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Notebook {
    struct Subject: Hashable, Sendable {
        let edition: Int
    }
    struct Snapshot: Hashable, Sendable {
        let id: Int
    }
    private(set) var seen: Set<Snapshot> = []
    @Action mutating func add() throws {
        try #when(seen.isEmpty)
        seen.insert(Snapshot(id: 1))
    }
    @Invariant var valid: Bool { seen.allSatisfy { $0.id == 1 } }
}
