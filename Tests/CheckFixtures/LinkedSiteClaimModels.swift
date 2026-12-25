import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedSiteClaimLeaf {
    private(set) var done = false
    private(set) var debug = 0

    @Action mutating func complete() throws {
        try #when(!done)
        let bit = try #oneOf(0...1)
        done = true
        debug = bit
    }

    @Reachable var didWork: Bool { done }
    @Reachable var debugObserved: Bool { debug == 1 }
}

@TLAModel
struct LinkedSiteClaimOwner {
    @Linked var first = LinkedSiteClaimLeaf()
    @Linked var second = LinkedSiteClaimLeaf()
    private(set) var firstSent = false
    private(set) var secondSent = false

    @Action mutating func triggerFirst() throws {
        try #when(!firstSent)
        firstSent = true
        try $first.send(.complete)
    }

    @Action mutating func triggerSecond() throws {
        try #when(!secondSent)
        secondSent = true
        try $second.send(.complete)
    }
}
