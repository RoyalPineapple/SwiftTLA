import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BellCopies {
    @Owned private(set) var bells: [MemberID<LoopBell>: LoopBell] = [:]

    @Outputs(of: \Self.bells)
    private mutating func receive(_ output: LoopBell.Output, from id: MemberID<LoopBell>) {
        switch output {
        case .ding: break
        }
    }

    @Action mutating func add(_ id: MemberID<LoopBell>, active: Bool) throws {
        try #when(bells[id] == nil)
        bells[id] = LoopBell()
        if active { bells[id]?.start() }
    }
}
