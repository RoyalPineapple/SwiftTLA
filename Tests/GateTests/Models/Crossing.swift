enum Light: CaseIterable { case red, amber, green }

@TLAModel struct Crossing {
    enum Walk: String, CaseIterable { case wait = "WAIT", go = "GO" }

    static let stopped: Set<Light> = [.red]

    private(set) var cars: Light = .red
    private(set) var people = Walk.wait
    private(set) var seen: Set<Light> = []

    @Action mutating func change(@In(Light.allCases) to: Light) throws {
        try #when(to != cars)
        try #when(people == .wait)
        seen = seen.union([cars])
        cars = to
    }

    @Action mutating func signal(to: Walk) throws {
        try #when(to == .wait || Self.stopped.contains(cars))
        people = to
    }

    @Invariant var peopleCrossOnlyOnRed: Bool { people == .wait || cars == .red }
    @Invariant var seenIsALight: Bool { seen.allSatisfy { Set(Light.allCases).contains($0) } }
}
