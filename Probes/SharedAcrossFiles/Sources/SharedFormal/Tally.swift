import ProbeKit

/// A library declared in its own Swift module. Its functions are ordinary Swift: the generated
/// machines of every model call these bodies directly (one body per definition).
@TLALibrary
public enum Tally {
    /// The sum of a sequence of integers.
    public static func total(_ items: [Int]) -> Int { items.reduce(0, +) }
    /// Whether a value is within a bound.
    public static func within(_ value: Int, _ bound: Int) -> Bool { value <= bound }
    /// The average, as a Double: used by the negative probe, where a guessed `-> Int` must fail.
    public static func mean(_ items: [Int]) -> Double { items.isEmpty ? 0 : Double(items.reduce(0, +)) / Double(items.count) }
    /// Not called by any model; must not appear in any export (reachable-only rule).
    public static func unused(_ value: Int) -> Int { value + 1 }
}
