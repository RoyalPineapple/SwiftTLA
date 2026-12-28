import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConfiguredAdmissionLeaf {
    let count: Int
    private(set) var chosen = 0

    @Assumption var positive: Bool { count > 0 }

    @Action mutating func raise() throws {
        try #when(chosen < count)
        chosen += 1
    }
}

@TLAModel
struct BoundAdmissionBox {
    let limit: Int
    @Owned private(set) var leaf: ConfiguredAdmissionLeaf

    init(limit: Int) {
        self.limit = limit
        leaf = ConfiguredAdmissionLeaf(count: limit)
    }

    @Action mutating func raise() throws { try leaf.raise() }
}

@TLAModel
struct BoundedAdmissionHolder {
    let ceiling: Int
    @Owned private(set) var nested: BoundAdmissionBox

    init(ceiling: Int) {
        self.ceiling = ceiling
        nested = BoundAdmissionBox(limit: ceiling)
    }

    @Assumption var fits: Bool {
        let withinLimit = ceiling <= 2
        return withinLimit
    }
    @Action mutating func raise() throws { try nested.raise() }
}

/// This role has real values only for a nonempty domain.
@TLAModel
struct AdmissionAlternative {
    let ids: [Int]
    private(set) var selected: Int

    init(ids: [Int]) {
        self.ids = ids
        selected = #anyOf(ids)
    }

    @Action mutating func tick() { selected = 1 }
}

@TLAModel
struct AdmissionWithEmptyPeer {
    let ids: [Int]
    let bound: Int
    @Owned private(set) var choices: AdmissionAlternative
    @Owned private(set) var fixed: ConfiguredAdmissionLeaf

    init(ids: [Int], bound: Int) {
        self.ids = ids
        self.bound = bound
        choices = AdmissionAlternative(ids: ids)
        fixed = ConfiguredAdmissionLeaf(count: bound)
    }

    @Action mutating func raise() throws { try fixed.raise() }
}

@TLAModel
struct AdmissionNeedsOwner {
    let ids: [Int]
    @Owned private(set) var choices: AdmissionAlternative
    init(ids: [Int]) {
        self.ids = ids
        choices = AdmissionAlternative(ids: ids)
    }

    @Assumption var ordered: Bool { ids.count < 3 }
    @Action mutating func tick() { choices.tick() }
}

/// Require the network member's bound setting, even when there are no selected claims.
@TLAModel
struct LinkedAdmissionGate {
    let count: Int
    @Linked var counter: ConfiguredAdmissionLeaf

    init(count: Int) {
        self.count = count
        counter = ConfiguredAdmissionLeaf(count: count)
    }

    @Assumption var short: Bool { count <= 2 }
    @Action mutating func raise() throws { try $counter.send(.raise) }
}

/// Choice exhaustion, a false setting and an invalid second offer are distinct.
@TLAModel
struct StandaloneAdmission {
    let order: [Int]
    let bound: Int
    private(set) var prefix: Int
    private(set) var value: Int

    init(order: [Int], bound: Int) {
        self.order = order
        self.bound = bound
        prefix = #anyOf(order)
        value = #anyOf([prefix + 2])
    }

    @Assumption var allowed: Bool {
        let positive = bound > 0
        return positive
    }
    @Invariant var inDomain: Bool { prefix <= 0 }
    @Action mutating func clear() throws {
        try #when(value > 0)
        value = 0
    }
}
