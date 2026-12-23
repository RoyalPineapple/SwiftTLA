/// What the compiler proved about one plain enum of a model: which of its cases the model treats alike.
///
/// The compiler writes one for each plain enum a model holds values of (`Model.valueSymmetries` in CheckedModel). A
/// search may then swap the cases that nothing tells apart and visit one state of each swapped family: TLC's
/// `SYMMETRY`, proved from the code instead of declared.
public struct ValueSymmetryFacts<Property: Hashable & Sendable>: Sendable {
    /// The formal value of each case, in the order the enum writes them.
    public let cases: [TLAValue]
    /// Positions of the cases the model's own code names. No swap moves them.
    public let fixed: Set<Int>
    /// For each claim a swap leaves unchanged once the cases it names stay put: those cases. A claim missing here
    /// tells the cases apart some other way, so it is checked without swaps.
    public let claims: [Property: Set<Int>]
    /// Whether the model has a `#choose` among values that hold the enum. Its pick follows the order of the cases, so
    /// a search with swaps confirms that each `#choose` it ran had one value to pick.
    public let choosesAmong: Bool
    /// False when the model tells the cases apart other than by equality. No search swaps them then.
    public let isSymmetric: Bool
    /// The configured sets of the enum's cases. A swap keeps each the same set.
    public let settings: [TLAValue]

    public init(cases: [TLAValue], fixed: Set<Int>, claims: [Property: Set<Int>], choosesAmong: Bool,
                isSymmetric: Bool, settings: [TLAValue]) {
        self.cases = cases
        self.fixed = fixed
        self.claims = claims
        self.choosesAmong = choosesAmong
        self.isSymmetric = isSymmetric
        self.settings = settings
    }

    /// The same facts with each claim as the model holding this one names it.
    package func mapProperties<Other>(_ name: (Property) -> Other) -> ValueSymmetryFacts<Other> {
        ValueSymmetryFacts<Other>(cases: cases, fixed: fixed,
            claims: Dictionary(claims.map { (name($0.key), $0.value) }) { first, _ in first },
            choosesAmong: choosesAmong, isSymmetric: isSymmetric, settings: settings)
    }
}

/// Everything one model's compiler output says about swapping values: its plain enums, and every text a value of the
/// model can have.
public struct ValueSymmetryModelFacts<Property: Hashable & Sendable>: Sendable {
    public let enums: [ValueSymmetryFacts<Property>]
    /// The formal texts of every enum case the model can hold and of its actions. Nil when the model holds free text,
    /// which could spell any case.
    public let texts: Set<String>?

    public init(enums: [ValueSymmetryFacts<Property>], texts: Set<String>?) {
        self.enums = enums
        self.texts = texts
    }

    /// A model the compiler said nothing about: no case of any enum may be swapped.
    public static var unknown: Self { .init(enums: [], texts: nil) }

    /// A model with nothing to swap and nothing a swap could meet.
    public static var none: Self { .init(enums: [], texts: []) }

    package func mapProperties<Other>(_ name: (Property) -> Other) -> ValueSymmetryModelFacts<Other> {
        .init(enums: enums.map { $0.mapProperties(name) }, texts: texts)
    }

    /// The facts of a model made of parts, such as a model and its members. One enum is the same enum in every part
    /// that holds it: swapping it is allowed only where every part allows it.
    package static func combining(_ parts: [Self], texts extra: Set<String> = []) -> Self {
        var texts: Set<String>? = extra
        var byCases: [[TLAValue]: [ValueSymmetryFacts<Property>]] = [:]
        var order: [[TLAValue]] = []
        for part in parts {
            if let own = part.texts { texts?.formUnion(own) } else { texts = nil }
            for facts in part.enums {
                if byCases[facts.cases] == nil { order.append(facts.cases) }
                byCases[facts.cases, default: []].append(facts)
            }
        }
        let enums = order.map { cases -> ValueSymmetryFacts<Property> in
            let all = byCases[cases]!
            var claims: [Property: Set<Int>] = [:]
            for facts in all { claims.merge(facts.claims) { $0.union($1) } }
            return .init(cases: cases, fixed: all.reduce(into: Set<Int>()) { $0.formUnion($1.fixed) }, claims: claims,
                         choosesAmong: all.contains(where: \.choosesAmong), isSymmetric: all.allSatisfy(\.isSymmetric),
                         settings: all.flatMap(\.settings))
        }
        return .init(enums: enums, texts: texts)
    }
}

/// The facts of one model as the SwiftTLAGate plugin writes them in its record of the module: claims and settings by
/// their formal names. A machine reads them with its own claims and configuration.
@_documentation(visibility: internal)
public struct ValueSymmetryRecord: Sendable {
    public struct Enumeration: Sendable {
        let cases: [TLAValue]
        let fixed: Set<Int>
        let claims: [String: Set<Int>]
        let choosesAmong: Bool
        let isSymmetric: Bool
        let settings: [String]

        public init(cases: [TLAValue], fixed: Set<Int>, claims: [String: Set<Int>], choosesAmong: Bool,
                    isSymmetric: Bool, settings: [String]) {
            self.cases = cases
            self.fixed = fixed
            self.claims = claims
            self.choosesAmong = choosesAmong
            self.isSymmetric = isSymmetric
            self.settings = settings
        }
    }

    let enums: [Enumeration]
    let texts: Set<String>?

    public init(enums: [Enumeration], texts: Set<String>?) {
        self.enums = enums
        self.texts = texts
    }

    /// The facts with each claim found by its Swift name, or else its formal name. A claim or setting the machine does not have makes the
    /// record useless: it was written for other code, so nothing is swapped.
    public func facts<Property: Hashable & Sendable>(
        properties: [Property: String], swiftNames: [Property: String], settings: TLAStateProjection?
    ) -> ValueSymmetryModelFacts<Property> {
        let byName = Dictionary((swiftNames.map { ($0.value, $0.key) }) + properties.map { ($0.value, $0.key) }) { first, _ in first }
        var enums: [ValueSymmetryFacts<Property>] = []
        for record in self.enums {
            var claims: [Property: Set<Int>] = [:]
            for (name, cases) in record.claims {
                guard let property = byName[name] else { return .unknown }
                claims[property] = cases
            }
            var values: [TLAValue] = []
            for name in record.settings {
                guard let token = TLAStateProjection.Token(validating: name),
                      let value = settings?.value(for: token) else { return .unknown }
                values.append(value)
            }
            enums.append(.init(cases: record.cases, fixed: record.fixed, claims: claims,
                               choosesAmong: record.choosesAmong, isSymmetric: record.isSymmetric, settings: values))
        }
        return .init(enums: enums, texts: texts)
    }
}

/// The swaps one search makes: every permutation of each enum's swappable cases, together.
package struct ValueSymmetryGroup: Sendable, Equatable {
    /// For each enum swapped, the cases that move, in blocks: a swap moves a case only within its block.
    package let blocks: [[TLAValue]]
    /// Each swap as a map from a case to the case it becomes. The first is no swap at all.
    private let permutations: [[TLAValue: TLAValue]]
    /// Every case some swap moves.
    private let moved: Set<TLAValue>

    /// The most swaps a search makes for each state. A larger group costs more than it saves.
    package static let maximumPermutations = 720

    package init?(blocks: [[TLAValue]]) {
        let blocks = blocks.filter { $0.count > 1 }
        var permutations: [[TLAValue: TLAValue]] = [[:]]
        for block in blocks {
            let orders = Self.orders(of: block)
            guard permutations.count * orders.count <= Self.maximumPermutations else { return nil }
            permutations = permutations.flatMap { prior in
                orders.map { order in
                    var map = prior
                    for (from, to) in zip(block, order) where from != to { map[from] = to }
                    return map
                }
            }
        }
        guard permutations.count > 1 else { return nil }
        self.blocks = blocks
        self.permutations = permutations
        moved = Set(blocks.joined())
    }

    private static func orders(of values: [TLAValue]) -> [[TLAValue]] {
        guard let first = values.first else { return [[]] }
        let rest = orders(of: Array(values.dropFirst()))
        return rest.flatMap { order in
            (0...order.count).map { position in
                var placed = order
                placed.insert(first, at: position)
                return placed
            }
        }
    }

    package var count: Int { permutations.count }

    /// The least of a state's swapped images: two states get the same one exactly when a swap turns one into the
    /// other. Images are ordered by a hash first, which needs no image built, and by the images themselves only
    /// between swaps whose hashes tie. Swaps that agree on the cases the state holds give the same image, so each is
    /// tried once.
    package func canonical(_ projection: TLAStateProjection) -> [TLAValue] {
        let values = projection.entries.map(\.value)
        var held: Set<TLAValue> = []
        for value in values { Self.collect(value, of: moved, into: &held) }
        guard !held.isEmpty else { return values }
        let keys = held.sorted()
        var seen: Set<[TLAValue]> = []
        var tied: [[TLAValue: TLAValue]] = []
        var least = Int.max
        for permutation in permutations {
            guard seen.insert(keys.map { permutation[$0] ?? $0 }).inserted else { continue }
            var hasher = Hasher()
            for value in values { hasher.combine(Self.hash(value, permutation)) }
            let hash = hasher.finalize()
            if hash < least {
                least = hash
                tied = [permutation]
            } else if hash == least {
                tied.append(permutation)
            }
        }
        var image = values.map { Self.apply(tied[0], to: $0) }
        for permutation in tied.dropFirst() {
            let other = values.map { Self.apply(permutation, to: $0) }
            if other.lexicographicallyPrecedes(image) { image = other }
        }
        return image
    }

    private static func collect(_ value: TLAValue, of moved: Set<TLAValue>, into held: inout Set<TLAValue>) {
        switch value {
        case .int, .bool: break
        case .string, .constant: if moved.contains(value) { held.insert(value) }
        case .set(let elements): for element in elements { collect(element, of: moved, into: &held) }
        case .tuple(let elements): for element in elements { collect(element, of: moved, into: &held) }
        case .record(let record): for field in record.fields { collect(field.value, of: moved, into: &held) }
        case .function(let pairs):
            for (key, value) in pairs {
                collect(key, of: moved, into: &held)
                collect(value, of: moved, into: &held)
            }
        }
    }

    /// A hash of the swapped image of `value`, without building it. Elements of a set and pairs of a function add up,
    /// so their order does not matter.
    private static func hash(_ value: TLAValue, _ permutation: [TLAValue: TLAValue]) -> Int {
        var hasher = Hasher()
        switch value {
        case .int, .bool:
            hasher.combine(value)
        case .string, .constant:
            hasher.combine(permutation[value] ?? value)
        case .set(let elements):
            hasher.combine(1)
            hasher.combine(elements.reduce(0) { $0 &+ hash($1, permutation) })
        case .tuple(let elements):
            hasher.combine(2)
            for element in elements { hasher.combine(hash(element, permutation)) }
        case .record(let record):
            hasher.combine(3)
            for field in record.fields {
                hasher.combine(field.name)
                hasher.combine(hash(field.value, permutation))
            }
        case .function(let pairs):
            hasher.combine(4)
            hasher.combine(pairs.reduce(0) { sum, pair in
                var entry = Hasher()
                entry.combine(hash(pair.key, permutation))
                entry.combine(hash(pair.value, permutation))
                return sum &+ entry.finalize()
            })
        }
        return hasher.finalize()
    }

    package static func apply(_ permutation: [TLAValue: TLAValue], to value: TLAValue) -> TLAValue {
        switch value {
        case .int, .bool: value
        case .string, .constant: permutation[value] ?? value
        case .set(let elements): .set(Set(elements.map { apply(permutation, to: $0) }))
        case .tuple(let elements): .tuple(elements.map { apply(permutation, to: $0) })
        case .record(let record): .record(TLARecord(record.fields.map { .init($0.name, apply(permutation, to: $0.value)) }))
        case .function(let pairs):
            .function(Dictionary(uniqueKeysWithValues: pairs.map { (apply(permutation, to: $0.key), apply(permutation, to: $0.value)) }))
        }
    }
}

/// The searches a check with swaps makes: one for each set of claims that keep the same cases in place, and one
/// without swaps for every claim no swap leaves unchanged.
package struct ValueSymmetryPlan<Property: Hashable & Sendable>: Sendable {
    package struct Search: Sendable {
        package let claims: Set<Property>
        package let group: ValueSymmetryGroup
        /// The cases that stay in place, as the report names them.
        package let fixed: [TLAValue]
        /// The cases that move, as the report names them.
        package let swapped: [TLAValue]
    }

    package let searches: [Search]
    /// The claims checked without swaps: temporal claims, and claims that tell the cases apart.
    package let unswapped: Set<Property>
    /// Whether some part of the model picks with `#choose` among values that hold a swapped case.
    package let chooses: Bool

    /// Nil when no claim of `checking` can be searched with swaps. `safety` are the claims checked state by state:
    /// invariants and reachability.
    package init?(_ model: ValueSymmetryModelFacts<Property>, checking: Set<Property>, safety: Set<Property>) {
        guard let texts = model.texts else { return nil }
        let usable = model.enums.filter { facts in
            guard facts.isSymmetric else { return false }
            // A swap rewrites a case's text wherever it appears, so no other value may have the same text.
            let own = Set(facts.cases.compactMap(\.symmetryText))
            guard own.count == facts.cases.count else { return false }
            let others = model.enums.filter { $0.cases != facts.cases }.flatMap(\.cases).compactMap(\.symmetryText)
            return own.isDisjoint(with: texts.subtracting(own).union(others))
        }
        guard !usable.isEmpty else { return nil }
        var groups: [[Set<Int>]: Set<Property>] = [:]
        var unswapped: Set<Property> = []
        for claim in checking {
            let kept = usable.map { $0.claims[claim] }
            guard safety.contains(claim), kept.allSatisfy({ $0 != nil }) else {
                unswapped.insert(claim)
                continue
            }
            groups[kept.map { $0! }, default: []].insert(claim)
        }
        var searches: [Search] = []
        for (kept, claims) in groups.sorted(by: { $0.value.count > $1.value.count }) {
            var blocks: [[TLAValue]] = []
            var fixed: [TLAValue] = []
            for (facts, claimKept) in zip(usable, kept) {
                let staying = facts.fixed.union(claimKept)
                fixed += facts.cases.indices.filter(staying.contains).map { facts.cases[$0] }
                // A swap keeps every configured set the same: cases move only among those in the same sets.
                let settings = facts.settings.map { setting -> Set<TLAValue> in
                    if case .set(let members) = setting { return members }
                    return []
                }
                var signatures: [[Bool]: [TLAValue]] = [:]
                var signatureOrder: [[Bool]] = []
                for (index, value) in facts.cases.enumerated() where !staying.contains(index) {
                    let signature = settings.map { $0.contains(value) }
                    if signatures[signature] == nil { signatureOrder.append(signature) }
                    signatures[signature, default: []].append(value)
                }
                blocks += signatureOrder.map { signatures[$0]! }
            }
            guard let group = ValueSymmetryGroup(blocks: blocks) else {
                unswapped.formUnion(claims)
                continue
            }
            searches.append(.init(claims: claims, group: group, fixed: fixed, swapped: group.blocks.flatMap { $0 }))
        }
        guard !searches.isEmpty else { return nil }
        self.searches = searches
        self.unswapped = unswapped
        chooses = usable.contains(where: \.choosesAmong)
    }
}

extension TLAValue {
    /// The text of a case written as text or as a model value.
    fileprivate var symmetryText: String? {
        switch self {
        case .string(let text), .constant(let text): text
        default: nil
        }
    }
}

/// Whether a `#choose` had more than one value to pick from while a search with swaps ran. Its pick follows the order
/// of the values, which a swap changes, so such a search cannot stand and the check searches again without swaps.
package enum ChoiceAmbiguity {
    @TaskLocal static var recorder: Locked<Bool>?

    /// Runs `body`, and says whether a `#choose` in it met two values that pass its test.
    package static func watching<Result>(_ body: () throws -> Result) rethrows -> (result: Result, ambiguous: Bool) {
        let recorder = Locked(false)
        let result = try $recorder.withValue(recorder) { try body() }
        return (result, recorder.withLock { $0 })
    }

    /// Whether a search is watching, so `#choose` should count every value that passes.
    static var isWatching: Bool { recorder != nil }

    static func recordAmbiguous() {
        recorder?.withLock { $0 = true }
    }
}

/// Whether a search with swaps is watching `#choose`, for the author's `#choose`, which inlines into the model.
@usableFromInline func _choiceAmbiguityIsWatched() -> Bool { ChoiceAmbiguity.isWatching }

@usableFromInline func _recordAmbiguousChoice() { ChoiceAmbiguity.recordAmbiguous() }
