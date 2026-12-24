import SwiftTLA

extension TLAValue {
    /// Swaps that leave the configuration fixed form equivalence classes.
    /// Each permutation within one class is a composition of these swaps.
    package static func interchangeableClasses(
        of candidates: Set<TLAValue>, configuration: [TLAValue], fixed: Set<String>
    ) -> [[TLAValue]] {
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
                if configuration.allSatisfy({ renamingModelValues($0, names: swap) == $0 }) {
                    parent[root(j)] = root(i)
                }
            }
        }
        var classes: [Int: [TLAValue]] = [:]
        for index in keys.indices { classes[root(index), default: []].append(keys[index]) }
        return classes.keys.sorted().compactMap { classes[$0] }.filter { $0.count > 1 }
    }

    private static func renamingModelValues(_ value: TLAValue, names: [String: String]) -> TLAValue {
        guard !names.isEmpty else { return value }
        switch value {
        case .constant(let name): return .constant(names[name] ?? name)
        case .set(let values): return .set(Set(values.map { renamingModelValues($0, names: names) }))
        case .tuple(let values): return .tuple(values.map { renamingModelValues($0, names: names) })
        case .record(let record): return .record(.init(record.fields.map {
            .init($0.name, renamingModelValues($0.value, names: names))
        }))
        case .function(let values): return .function(Dictionary(uniqueKeysWithValues: values.map {
            (renamingModelValues($0.key, names: names), renamingModelValues($0.value, names: names))
        }))
        case .int, .bool, .string: return value
        }
    }
}
