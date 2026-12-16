import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProcessPositionDomainFixture {
    var observed: Set<Int> = []
    var members: Range<Int> { 0..<2 }

    @Process mutating func record(@In(\Self.members) id: Int) async {
        await mark(id)
    }

    mutating func mark(_ id: Int) {
        observed.insert(id)
    }

    @Invariant("ExactDomain") var exactDomain: Bool { positionDomain == Set([0, 1]) }
    @Invariant("SmallerDomain") var smallerDomain: Bool { positionDomain == Set([0]) }
    @Invariant("OtherKey") var otherKey: Bool { positionDomain == Set([0, 2]) }
}
