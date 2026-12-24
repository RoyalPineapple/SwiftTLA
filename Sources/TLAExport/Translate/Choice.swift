import SwiftTLACheckedModel
import SwiftTLAIntegerEncoding

extension Translator {
    /// A pick by the order of the cases depends on their names, so a `SYMMETRY` that permutes model-value cases
    /// would join states that pick different members.
    private func ordersCases(of family: ModelType.Enumeration) {
        if family.cases.contains(where: \.isModelValue) { orderedFamilies.insert(family) }
    }

    /// Swift compares formal values. A bare CHOOSE is free to pick any
    /// matching member, including a different one when a set is reordered.
    func leastChoice(_ matches: TLA, element: ModelType) -> TLA? {
        switch element {
        case .bool:
            return .ifThenElse(.infix(.isIn, .bool(false), matches), .bool(false), .bool(true))
        case .enumeration(let family) where !family.tagged && !family.isUnion:
            let ordered = family.cases.sorted(by: Self.precedes)
            guard let last = ordered.last else { return nil }
            ordersCases(of: family)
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
        case .dictionary, .totalMap:
            let recorded = orderedFamilies
            guard let precedes = formalOrder(element) else {
                orderedFamilies = recorded
                return nil
            }
            let candidates = fresh("candidates"), first = fresh("first"), other = fresh("other")
            let lhs = TLA.name(first), rhs = TLA.name(other)
            let atMost = TLA.infix(.or, .infix(.equal, lhs, rhs), precedes(lhs, rhs))
            let minimal = TLA.quantified(.forAll, other, in: .name(candidates), atMost)
            return .letIn(candidates, matches, .choose(first, in: .name(candidates), minimal))
        default: return nil
        }
    }

    /// Whether one value comes strictly before another in the order of formal values that Swift's `#choose` picks by
    /// (`TLAValue`'s `<`), or nil for a shape whose order is not written here. A function compares its keys in order,
    /// each key and then its value, and a function that runs out of keys first comes first.
    private func formalOrder(_ type: ModelType) -> ((TLA, TLA) -> TLA)? {
        switch type {
        case .bool:
            return { .infix(.and, .infix(.equal, $0, .bool(false)), .infix(.equal, $1, .bool(true))) }
        case .int:
            return { a, b in self.words.map { .call(TLAName(known: $0.less), [a, b]) } ?? .infix(.less, a, b) }
        case .enumeration(let family) where !family.tagged && !family.isUnion:
            let ordered = family.cases.sorted(by: Self.precedes)
            guard !ordered.isEmpty else { return nil }
            ordersCases(of: family)
            func rank(_ value: TLA) -> TLA {
                var result = TLA.int(ordered.count - 1)
                for (index, item) in ordered.enumerated().dropLast().reversed() {
                    result = .ifThenElse(.infix(.equal, value, caseValue(item, of: family)), .int(index), result)
                }
                return result
            }
            return { .infix(.less, rank($0), rank($1)) }
        case .dictionary(let key, let value), .totalMap(let key, let value):
            guard let keyPrecedes = formalOrder(key), let valuePrecedes = formalOrder(value) else { return nil }
            return { f, g in
                let inF = { (k: TLA) in TLA.infix(.isIn, k, .prefix(.domain, f)) }
                let inG = { (k: TLA) in TLA.infix(.isIn, k, .prefix(.domain, g)) }
                func agree(_ k: TLA) -> TLA {
                    .infix(.and, .infix(.and, inF(k), inG(k)), .infix(.equal, .apply(f, [k]), .apply(g, [k])))
                }
                let keys = TLA.infix(.union, .prefix(.domain, f), .prefix(.domain, g))
                let candidate = self.fresh("key"), earlier = self.fresh("earlier"), later = self.fresh("later")
                let differs = self.fresh("differs")
                // The least key on which the two disagree: missing from one of them, or with another value.
                let agreeBefore = TLA.quantified(.forAll, earlier, in: keys,
                    .infix(.implies, keyPrecedes(.name(earlier), .name(candidate)), agree(.name(earlier))))
                let firstDifference = TLA.choose(candidate, in: keys, .infix(.and, .prefix(.not, agree(.name(candidate))), agreeBefore))
                let k = TLA.name(differs)
                // In both: the values decide. In `f` only: `f` comes first when `g` has a later key in that place.
                // In `g` only: `f` comes first when it has no later key, so it ran out first.
                let decided = TLA.ifThenElse(.infix(.and, inF(k), inG(k)), valuePrecedes(.apply(f, [k]), .apply(g, [k])),
                    .ifThenElse(inF(k),
                        .quantified(.exists, later, in: .prefix(.domain, g), keyPrecedes(k, .name(later))),
                        .prefix(.not, .quantified(.exists, later, in: .prefix(.domain, f), keyPrecedes(k, .name(later))))))
                return .infix(.and, .infix(.notEqual, f, g), .letIn(differs, firstDifference, decided))
            }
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
