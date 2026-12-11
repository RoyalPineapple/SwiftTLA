/// The symmetry that a model's key type parameters give TLC for one configuration.
///
/// A step body generic over an equality-only key type commutes with every renaming of keys (the compiler
/// rejects ordering, arithmetic and order-dependent choice over keys). A renaming that also leaves the
/// configuration unchanged therefore maps the reachable graph onto itself and each invariant's verdict
/// onto itself, which is when TLC's `SYMMETRY` is sound for a safety check.
///
/// Keys `a` and `b` are interchangeable when swapping them leaves every configured value unchanged. That
/// relation is an equivalence, and the permutations that map each of its classes onto itself are exactly
/// the group the swaps generate. So the classes are found with n(n-1)/2 comparisons and no search. The
/// group can be smaller than the configuration's whole stabilizer; that costs reduction, not soundness.
struct DerivedKeySymmetry: Sendable {
    /// The operator the module defines and the `.cfg` selects with `SYMMETRY`.
    let operatorName: String
    /// The definitions written after the module's body.
    let definitions: [String]
    /// The configured constant that holds the classes, when the operator does not permute every key.
    let classes: (name: String, value: TLAValue)?

    /// The largest number of permutations of one class that the export gives TLC: 7! = 5,040. TLC computes
    /// a canonical form for each state with work proportional to the group, so a larger class can cost
    /// more than it saves; its keys are left in place.
    static let classLimit = SymmetryReduction.enabled(maximumPermutationCount: 5_040)

    /// The classes of keys in `candidates` that no configured value tells apart, each with at least two
    /// keys and within `limit`, in key order. `fixed` names model values the module itself writes; those
    /// keys are told apart by the module and are in no class.
    static func interchangeableClasses(of candidates: Set<TLAValue>, configuration: [TLAValue],
                                       fixed: Set<String>, limit: SymmetryReduction = classLimit) -> [[TLAValue]] {
        guard case .enabled(let maximumPermutationCount) = limit else { return [] }
        let keys = candidates.filter { key in
            guard case .constant(let name) = key else { return false }
            return !fixed.contains(name)
        }.sorted { $0.description < $1.description }
        var parent = Array(keys.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index { index = parent[index] }
            return index
        }
        for i in keys.indices {
            for j in keys.indices where j > i && root(i) != root(j) {
                guard case .constant(let a) = keys[i], case .constant(let b) = keys[j] else { continue }
                let swap = [a: b, b: a]
                if configuration.allSatisfy({ RenderedSpecification.renamingModelValues($0, names: swap) == $0 }) {
                    parent[root(j)] = root(i)
                }
            }
        }
        var classes: [Int: [TLAValue]] = [:]
        for index in keys.indices { classes[root(index), default: []].append(keys[index]) }
        return classes.keys.sorted().compactMap { classes[$0] }.filter { members in
            guard members.count > 1 else { return false }
            var permutations = 1
            for factor in 2...members.count {
                let (product, overflow) = permutations.multipliedReportingOverflow(by: factor)
                guard !overflow, product <= maximumPermutationCount else { return false }
                permutations = product
            }
            return true
        }
    }

    /// The symmetry over the key type parameters `keys` (each name's configured set), given the configured
    /// `parameters`, or nil when every key is told apart or a key type does not export as model values.
    ///
    /// `sources` are the module texts the definitions join; their names avoid every name in them.
    static func derive(parameters: [(name: String, value: TLAValue)], keys: [String: Set<TLAValue>],
                       typeParameters: [String], fixed: Set<String>, sources: [String]) -> Self? {
        // TLC permutes model values only.
        let eligible = typeParameters.filter { name in
            guard let members = keys[name], !members.isEmpty else { return false }
            return members.allSatisfy { if case .constant = $0 { true } else { false } }
        }
        guard !eligible.isEmpty else { return nil }
        let candidates = eligible.reduce(into: Set<TLAValue>()) { $0.formUnion(keys[$1] ?? []) }
        let classes = interchangeableClasses(of: candidates, configuration: parameters.map(\.value), fixed: fixed)
        guard !classes.isEmpty else { return nil }

        func available(_ base: String) -> String {
            var name = base
            while sources.contains(where: { $0.contains(name) }) { name += "_" }
            return name
        }
        let operatorName = available((eligible.count == 1 ? eligible[0] : "TypeParameter") + "Symmetry")
        let prefix = available("__SwiftTLAKeySymmetry")
        let library = "\(prefix)TLC"
        let instance = "LOCAL \(library) == INSTANCE TLC"
        if eligible.count == 1, classes.count == 1, Set(classes[0]) == keys[eligible[0]] {
            return Self(operatorName: operatorName,
                definitions: [instance, "\(operatorName) == \(library)!Permutations(\(eligible[0]))"], classes: nil)
        }
        let constant = available(operatorName + "Classes")
        let (permutation, member, key) = (prefix + "P", prefix + "C", prefix + "K")
        return Self(operatorName: operatorName, definitions: [
            "CONSTANT \(constant)",
            instance,
            "\(operatorName) == {\(permutation) \\in \(library)!Permutations(UNION \(constant)) :\n"
                + "    \\A \(member) \\in \(constant) : \\A \(key) \\in \(member) : \(permutation)[\(key)] \\in \(member)}"
        ], classes: (constant, .set(Set(classes.map { .set(Set($0)) }))))
    }
}
