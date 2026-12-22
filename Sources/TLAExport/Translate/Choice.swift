import SwiftTLACheckedModel
import SwiftTLAIntegerEncoding

extension Translator {
    /// Swift compares formal values. A bare CHOOSE is free to pick any
    /// matching member, including a different one when a set is reordered.
    func leastChoice(_ matches: TLA, element: ModelType) -> TLA? {
        switch element {
        case .bool:
            return .ifThenElse(.infix(.isIn, .bool(false), matches), .bool(false), .bool(true))
        case .enumeration(let family) where !family.tagged && !family.isUnion:
            let ordered = family.cases.sorted(by: Self.precedes)
            guard let last = ordered.last else { return nil }
            let candidates = fresh("candidates")
            var result = caseValue(last, of: family)
            for item in ordered.dropLast().reversed() {
                let value = caseValue(item, of: family)
                result = .ifThenElse(.infix(.isIn, value, .name(candidates)), value, result)
            }
            return .letIn(candidates, matches, result)
        case .int, .string, .array(.int), .array(.bool):
            let candidates = fresh("candidates"), first = fresh("first"), other = fresh("other")
            let lhs = TLA.name(first), rhs = TLA.name(other)
            let order: TLA
            if element == .string {
                let left = fresh("left"), right = fresh("right")
                let bytes = lexicographic(.name(left), .name(right)) { .infix(.less, $0, $1) }
                order = .letIn(left, .call(Prelude.utf8.name, [lhs]), .letIn(right, .call(Prelude.utf8.name, [rhs]), bytes))
            } else if case .array(let item) = element {
                order = lexicographic(lhs, rhs) { a, b in
                    if item == .bool {
                        return .infix(.and, .infix(.equal, a, .bool(false)), .infix(.equal, b, .bool(true)))
                    }
                    return words.map { .call(TLAName(known: $0.less), [a, b]) } ?? .infix(.less, a, b)
                }
            } else if let words {
                order = .call(TLAName(known: words.lessEqual), [lhs, rhs])
            } else {
                order = .infix(.lessOrEqual, lhs, rhs)
            }
            let minimal = TLA.quantified(.forAll, other, in: .name(candidates), order)
            return .letIn(candidates, matches, .choose(first, in: .name(candidates), minimal))
        default: return nil
        }
    }

    /// The first different element decides. Only a shared prefix is ordered
    /// by length. Quantify over common positions so neither subscript can fail.
    private func lexicographic(_ lhs: TLA, _ rhs: TLA, less: (TLA, TLA) -> TLA) -> TLA {
        let index = fresh("index"), earlier = fresh("earlier")
        let common = TLA.infix(.intersection, .prefix(.domain, lhs), .prefix(.domain, rhs))
        func equal(_ position: TLAName) -> TLA {
            .infix(.equal, .apply(lhs, [.name(position)]), .apply(rhs, [.name(position)]))
        }
        let prefix = TLA.infix(.range, .int(1), .infix(.minus, .name(index), .int(1)))
        let equalBefore = TLA.quantified(.forAll, earlier, in: prefix, equal(earlier))
        let left = TLA.apply(lhs, [.name(index)]), right = TLA.apply(rhs, [.name(index)])
        let firstDifference = TLA.quantified(.exists, index, in: common, .infix(.and, less(left, right), equalBefore))
        let noLonger = TLA.infix(.subsetOrEqual, .prefix(.domain, lhs), .prefix(.domain, rhs))
        return .infix(.or, firstDifference, .infix(.and, noLonger, .quantified(.forAll, index, in: common, equal(index))))
    }

    private static func precedes(_ lhs: ModelType.Enumeration.Case, _ rhs: ModelType.Enumeration.Case) -> Bool {
        switch (lhs.encoding, rhs.encoding) {
        case (.integer(let left), .integer(let right)): left < right
        case (.integer, _), (.string, .modelValue): true
        case (_, .integer), (.modelValue, .string): false
        default: lhs.text.utf8.lexicographicallyPrecedes(rhs.text.utf8)
        }
    }
}
