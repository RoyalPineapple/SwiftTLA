import SwiftTLA

/// The checks that Swift `Int` arithmetic stays in range, each defined once in the module that uses it.
///
/// A guard reads `SwiftAddOK(x, y)` instead of repeating the range test at every site. TLC evaluates the
/// small-operand test first, so it decides most sites without building the 64-bit bounds.
final class SwiftArithmeticOperators {
    enum Check: CaseIterable {
        case add, subtract, multiply, negate

        var stem: String {
            switch self {
            case .add: "SwiftAddOK"
            case .subtract: "SwiftSubtractOK"
            case .multiply: "SwiftMultiplyOK"
            case .negate: "SwiftNegateOK"
            }
        }
    }

    private var occupied: Set<String>
    private var names: [Check: String] = [:]
    private var boundNames: (minimum: String, maximum: String)?
    private let lhs: String
    private let rhs: String

    init(reserving names: Set<String>) {
        occupied = names
        func fresh(_ stem: String) -> String {
            var name = stem
            while names.contains(name) { name += "_" }
            return name
        }
        lhs = fresh("lhs")
        rhs = fresh("rhs")
    }

    /// Reserve more names before the first check is written.
    func reserve(_ names: Set<String>) {
        occupied.formUnion(names)
    }

    private func name(_ stem: String) -> String {
        var name = stem
        var suffix = 1
        while !occupied.insert(name).inserted {
            suffix += 1
            name = "\(stem)\(suffix)"
        }
        return name
    }

    /// The smallest and largest Swift `Int`.
    var bounds: (minimum: String, maximum: String) {
        if let boundNames { return boundNames }
        let chosen = (name("SwiftIntMin"), name("SwiftIntMax"))
        boundNames = chosen
        return chosen
    }

    /// The guard that `operation` on `operands` stays in range.
    func check(_ check: Check, _ operands: [TLAExpressionSource]) throws -> TLAExpressionSource {
        _ = bounds
        let callee: String
        if let existing = names[check] {
            callee = existing
        } else {
            callee = name(check.stem)
            names[check] = callee
        }
        return try TLAExpressionSource.reference(callee).applying(operands)
    }

    /// The definitions of every check used, after the bounds they read.
    var definitions: [String] {
        guard let (minimum, maximum) = boundNames else { return [] }
        var result = [
            "LOCAL \(minimum) == \(InitialIntFailureObservation.checkedIntegerLiteral(.min))",
            "LOCAL \(maximum) == \(InitialIntFailureObservation.checkedIntegerLiteral(.max))"
        ]
        for check in Check.allCases {
            guard let name = names[check] else { continue }
            let small = check == .multiply ? 40000 : 1000000000
            switch check {
            case .negate:
                result.append("LOCAL \(name)(\(lhs)) == "
                    + "IF \(lhs) >= -\(small) /\\ \(lhs) <= \(small) THEN TRUE ELSE \(lhs) # \(minimum)")
            case .add, .subtract, .multiply:
                let operandsAreSmall = "\(lhs) >= -\(small) /\\ \(lhs) <= \(small) /\\ \(rhs) >= -\(small) /\\ \(rhs) <= \(small)"
                let exact = switch check {
                case .add:
                    "IF \(rhs) > 0 THEN \(lhs) <= \(maximum) - \(rhs) ELSE IF \(rhs) < 0 THEN \(lhs) >= \(minimum) - \(rhs) ELSE TRUE"
                case .subtract:
                    "IF \(rhs) > 0 THEN \(lhs) >= \(minimum) + \(rhs) ELSE IF \(rhs) < 0 THEN \(lhs) <= \(maximum) + \(rhs) ELSE TRUE"
                default:
                    "\(lhs) * \(rhs) >= \(minimum) /\\ \(lhs) * \(rhs) <= \(maximum)"
                }
                result.append("LOCAL \(name)(\(lhs), \(rhs)) == IF \(operandsAreSmall) THEN TRUE ELSE \(exact)")
            }
        }
        return result
    }
}
