/// The cases of the compiler's `CompiledValueType` (Sources/SwiftTLA/CompiledValueType.swift) that a
/// state variable can have, and the TLA+ predicate each one implies. The renderer would write one
/// `TypeOK` from the resolved type of every state variable, the same types the emitter gives the
/// generated Swift. Swift's type checker has already proved the generated machine keeps them; TLC then
/// checks that the RENDERED `Init` and `Next` keep them too.
indirect enum ValueType {
    case int, bool, string
    case bounded(Int, Int)            // idea 2: Bounded<Low, High>
    case finite([String])             // an enum's cases, as rendered
    case parameter(String)            // a key type parameter: its CONSTANT set of model values
    case set(ValueType)
    case array(ValueType)             // a sequence
    case dictionary(ValueType, ValueType)
    case record([(String, ValueType)])
    case oneOf(ValueType, ValueType)
    case tuple([ValueType])
}

/// A predicate, not a set: `Seq(Int)`, `SUBSET Int` and the set of partial functions are infinite or
/// exponential, but checking that one value belongs to them is linear in its size. Conjuncts that
/// check shape come first, so TLC's left-to-right `/\` never reads a field that is not there.
func typePredicate(_ x: String, _ type: ValueType, depth: Int = 0) -> String {
    let e = "e\(depth)"
    switch type {
    case .int: return "\(x) \\in Int"
    case .bool: return "\(x) \\in BOOLEAN"
    case .string: return "\(x) \\in STRING"
    case .bounded(let low, let high): return "\(x) \\in \(low)..\(high)"
    case .finite(let cases): return "\(x) \\in {\(cases.map { "\"\($0)\"" }.joined(separator: ", "))}"
    case .parameter(let name): return "\(x) \\in \(name)"
    case .set(let element):
        return "IsFiniteSet(\(x)) /\\ \\A \(e) \\in \(x) : \(typePredicate(e, element, depth: depth + 1))"
    case .array(let element):
        return "DOMAIN \(x) = 1..Len(\(x)) /\\ \\A \(e) \\in DOMAIN \(x) : "
            + "(\(typePredicate("\(x)[\(e)]", element, depth: depth + 1)))"
    case .dictionary(let key, let value):
        return "\\A \(e) \\in DOMAIN \(x) : (\(typePredicate(e, key, depth: depth + 1))) /\\ "
            + "(\(typePredicate("\(x)[\(e)]", value, depth: depth + 1)))"
    case .record(let fields):
        return (["DOMAIN \(x) = {\(fields.map { "\"\($0.0)\"" }.joined(separator: ", "))}"]
            + fields.map { "(\(typePredicate("\(x).\($0.0)", $0.1, depth: depth)))" }).joined(separator: " /\\ ")
    case .oneOf(let first, let second):
        return "(\(typePredicate(x, first, depth: depth))) \\/ (\(typePredicate(x, second, depth: depth)))"
    case .tuple(let elements):
        return (["DOMAIN \(x) = 1..\(elements.count)"]
            + elements.enumerated().map { "(\(typePredicate("\(x)[\($0.offset + 1)]", $0.element, depth: depth)))" })
            .joined(separator: " /\\ ")
    }
}

func renderedTypeOK(_ variables: [(String, ValueType)]) -> String {
    "TypeOK ==\n" + variables.map { "  /\\ \(typePredicate($0.0, $0.1))" }.joined(separator: "\n")
}
