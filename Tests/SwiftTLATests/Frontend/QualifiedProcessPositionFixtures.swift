import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedProcessPosition {
    private(set) var progress = 0

    @Process private static func run() async throws {
        try await advance()
        try await finish()
    }

    @Step private mutating func advance() throws {
        try #when(self.position == .advance)
        progress = 1
    }

    @TLAName("finished") @Step private mutating func finish() throws {
        try #when(.finished != self.position)
        progress = 2
    }

    @Invariant var phaseMatchesProgress: Bool {
        let position = progress
        return (position == 0 && self.position == .advance)
            || (position == 1 && .finish == self.position)
            || (position == 2 && self.position == .finished)
    }

    @Reachable var complete: Bool { .finished == self.position && progress == 2 }
}

@TLAModel
struct QualifiedFamilyPosition {
    private(set) var completed: Set<Int> = []

    @Process private static func run(@In(0...1) member: Int) async throws {
        try await mark(member)
    }

    @Step private mutating func mark(_ member: Int) throws {
        try #when(.finished != self.position[member])
        completed.insert(member)
    }

    @Invariant var completedMembersAreFinished: Bool {
        (0...1).allSatisfy { member in completed.contains(member) == (.finished == self.position[member]) }
    }

    @Invariant var outsideDomain: Bool { self.position[2] != .finished }
}
