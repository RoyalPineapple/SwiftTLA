/// An integer in `Low...High`, with the bounds in its type. `Bounded<1, 12>` is an hour: TLA+'s `1..12`.
/// The type says the domain once; the generated machine, the TLA+ export and the configuration read it
/// from the type, so they cannot disagree.
struct Bounded<let Low: Int, let High: Int>: Hashable, Comparable, Sendable, CustomStringConvertible {
    let value: Int

    /// Nil outside the bounds. A step that would leave the domain fails there, as a TLA+ `TypeOK` would.
    init?(_ value: Int) {
        guard Self.domain.contains(value) else { return nil }
        self.value = value
    }

    /// Swift cannot state `Low <= High` as a requirement (a value generic takes no `<`), so an empty
    /// domain is not a compile error. The SwiftTLA compiler would diagnose it at the declaration.
    static var domain: ClosedRange<Int> {
        precondition(Low <= High, "Bounded<\(Low), \(High)> is empty")
        return Low...High
    }

    static var all: [Self] { domain.map { Self(uncheckedValue: $0) } }
    static var tlaDomain: String { "\(Low)..\(High)" }

    private init(uncheckedValue: Int) { value = uncheckedValue }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
    var description: String { "\(value)" }
}
