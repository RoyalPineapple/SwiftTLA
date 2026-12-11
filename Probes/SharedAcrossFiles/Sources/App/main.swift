import SharedFormal

for (name, facts, modules) in [
    ("Warehouse", Warehouse.typeFacts, Warehouse.tlaModules),
    ("AbstractCache", AbstractCache.typeFacts, AbstractCache.tlaModules),
    ("RefiningCache", RefiningCache.typeFacts, RefiningCache.tlaModules),
] {
    print("== \(name): types the model's macro derived from declarations in another module")
    facts.forEach { print("  \($0)") }
    print("== \(name): TLA+ export")
    modules.forEach { print($0) }
}

let state = Warehouse.State(items: [1, 2, 3], owner: Node(id: 2), limit: 5)
for invariant in Warehouse.invariants { print("Warehouse.\(invariant.name) holds:", invariant.holds(state)) }
let concrete = RefiningCache.State(cache: [Node(id: 1): .shared], line: .shared, pending: 1)
print("RefiningCache maps", RefiningCache.refinement(concrete).map(\.field))
