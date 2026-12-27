import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FamilyDrawSite {
    @Outputs enum Output: Hashable, Sendable { case ran(member: Bool) }
    private(set) var pending = false
    private(set) var mode = 0

    @Action mutating func arm(@In(0...5) mode: Int) {
        self.mode = mode
        pending = true
    }

    // Returning to this same step without a write or an output is silent.
    @Process private static func run(_ member: Bool) async throws {
        while true { try await offer(member) }
    }

    @Step private mutating func offer(_ member: Bool) throws {
        try #when(pending && mode != 0 && (mode != 1 || !member) && (mode != 2 || member))
        if mode != 3 && (mode != 4 || member) {
            pending = false
            outputs.ran(member: member)
        }
    }
}

@TLAModel
struct FamilyDrawRoom {
    @Outputs enum Output: Hashable, Sendable { case firstRan(member: Bool), secondRan(member: Bool) }
    @Owned private(set) var first = FamilyDrawSite()
    @Owned private(set) var second = FamilyDrawSite()

    @Action mutating func start(@In(0...5) mode: Int) {
        first.arm(mode: mode)
        second.arm(mode: 5)
    }

    @Outputs(of: \Self.first)
    private mutating func fromFirst(_ event: FamilyDrawSite.Output) {
        switch event {
        case .ran(let member): outputs.firstRan(member: member)
        }
    }

    @Outputs(of: \Self.second)
    private mutating func fromSecond(_ event: FamilyDrawSite.Output) {
        switch event {
        case .ran(let member): outputs.secondRan(member: member)
        }
    }
}
