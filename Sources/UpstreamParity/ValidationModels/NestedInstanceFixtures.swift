import SwiftTLA
import SwiftTLAMacros

@TLAName("Leaf") @TLAModel
struct NestedInstanceLeaf {
    private(set) var left = 2
    private(set) var right = 5

    @TLAName("Stay") @Action mutating func stay() throws { try #when(true) }
}

@TLAName("Middle") @TLAModel
struct NestedInstanceMiddle {
    private(set) var left = 2
    private(set) var right = 5

    @TLAName("Stay") @Action mutating func stay() throws { try #when(true) }

    @TLAName("InnerClaim") @Refinement var inner: NestedInstanceLeaf {
        NestedInstanceLeaf(left: left, right: right)
    }
}

@TLAName("NestedInstance") @TLAModel
struct NestedInstanceSource {
    private(set) var primary = 2
    private(set) var secondary = 5

    @TLAName("Stay") @Action mutating func stay() {
        primary += secondary / secondary - 1
    }

    @TLAName("OuterClaim") @Refinement var outer: NestedInstanceMiddle {
        NestedInstanceMiddle(left: primary, right: secondary)
    }
}

@TLAModel
struct QualifiedMappingTarget {
    private(set) var left = 2
    private(set) var right = 5

    @TLAName("Stay") @Action mutating func stay() throws { try #when(true) }
}
