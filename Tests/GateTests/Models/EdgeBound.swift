// Only 0, 1 and 2 enter the graph. The checker also asks about excluded successors.
// From 2, the largest step reaches 4 at the boundary. No step from the graph reaches 5.
@TLAModel struct EdgeBound {
    private(set) var count = 0

    @Action mutating func add(@In(1...2) amount: Int) throws {
        try #when(count < 4)
        count += amount
    }

    @ActionConstraint func smallStep(next: Self) -> Bool { next.count <= count + 1 && next.count <= 2 }
    @Reachable var canReachTwo: Bool { count == 2 }
    @Reachable var canReachFour: Bool { count == 4 }
    @Reachable var canReachFive: Bool { count == 5 }
}
