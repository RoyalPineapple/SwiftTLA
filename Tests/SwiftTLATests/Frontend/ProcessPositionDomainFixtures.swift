import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProcessPositionDomainFixture {
    private(set) var observed: Set<Int> = []
    var members: Range<Int> { 0..<2 }

    @Process private static func record(@In(\Self.members) id: Int) async throws {
        try await mark(id)
    }

    private mutating func mark(_ id: Int) {
        observed.insert(id)
    }

    @Invariant("ExactDomain") var exactDomain: Bool { positionDomain == Set([0, 1]) }
    @Invariant("SmallerDomain") var smallerDomain: Bool { positionDomain == Set([0]) }
    @Invariant("OtherKey") var otherKey: Bool { positionDomain == Set([0, 2]) }
}
