import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SelectedRecordAction {
    struct Packet: Hashable, Sendable {
        let count: Int
        let ready: Bool
    }

    private(set) var query: Packet = Packet(count: 3, ready: false)
    private(set) var seen: Bool = false

    var admissiblePackets: Set<Packet> { Set([Packet(count: 1, ready: false)]) }

    @Action("write") mutating func write(@In(\Self.admissiblePackets) packet: Packet) {
        query = packet
    }

    @Action("probe") mutating func probe() throws {
        try require(isEnabled(.action(.write(packet: query))))
        seen = true
    }

    @Invariant("CanWrite") var canWrite: Bool { isEnabled(.action(.write(packet: query))) }
}

@TLAModel
struct NestedSetActionDomain {
    @TLADomain(IntRange(1, through: 3)) package let limit: Int
    private(set) var value: Int = 0

    var base: Set<Int> { Set(1...limit) }
    var union4: Set<Int> { base.union(base).union(base).union(base).union(base) }
    var union8: Set<Int> { union4.union(base).union(base).union(base).union(base) }
    var union12: Set<Int> { union8.union(base).union(base).union(base).union(base) }
    var union16: Set<Int> { union12.union(base).union(base).union(base).union(base) }
    var union20: Set<Int> { union16.union(base).union(base).union(base).union(base) }
    var union24: Set<Int> { union20.union(base).union(base).union(base).union(base) }
    var low: Set<Int> { Set(1...2) }
    var middle: Set<Int> { Set(2...2) }
    var domain: Set<Int> { union24.intersection(base).subtracting(low.subtracting(middle)) }

    @Action("select") mutating func select(@In(\Self.domain) item: Int) { value = item }
    @Action("reset") mutating func reset() { value = 0 }
}
