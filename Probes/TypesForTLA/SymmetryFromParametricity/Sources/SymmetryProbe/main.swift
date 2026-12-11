/// Runs both models over model values and prints, for each configuration: the symmetry classes the
/// compiler would derive, the TLA+ it would render, the full and reduced state counts, the orbit count
/// of the full graph, and the soundness test. Exits nonzero if any reduced count differs from the orbit
/// count or any permutation fails to commute.

func report<Model: GenericModel>(_ title: String, _ model: Model.Type, _ configuration: Model.Configuration,
                                 keys: [ModelValue], group override: [[ModelValue: ModelValue]]? = nil,
                                 expectSound: Bool = true) -> Bool
where Model.Key == ModelValue, Model.State: CheckerOrdered {
    let classes = symmetryClasses(of: configuration, keys: keys)
    let group = override ?? permutations(preserving: classes)
    let exploration = Exploration<Model>(configuration: configuration, group: group)
    let full = exploration.reachable(reduced: false)
    let reduced = exploration.reachable(reduced: true)
    let orbits = Set(full.map(exploration.canonical)).count
    let commutes = exploration.permutationsCommuteWithSteps(on: full)
    let sound = commutes && reduced.count == orbits
    print("""
        \(title)
          classes   \(classes.map { "{" + $0.map(\.description).joined(separator: ",") + "}" }.joined(separator: " "))
          group     \(group.count) permutations
          states    full \(full.count), reduced \(reduced.count), orbits of full \(orbits)
          sound     \(commutes ? "every permutation commutes with the step body" : "a permutation does NOT commute")\
        \(override == nil ? "" : " (group forced, not derived)")
        """)
    if override == nil {
        let rendered = renderedSymmetry(typeParameter: "Key", classes: classes)
        print("  module    " + rendered.module.split(separator: "\n").joined(separator: "\n            "))
        if !rendered.cfg.isEmpty { print("  cfg       " + rendered.cfg.split(separator: "\n").joined(separator: "\n            ")) }
    }
    print()
    return sound == expectSound
}

var failures = 0

for count in 0...6 {
    let keys = ModelValue.first(count)
    if !report("KeyedVisit, keys = Key = \(count) model values", KeyedVisit<ModelValue>.self,
           .init(keys: Set(keys)), keys: keys) { failures += 1 }
}

// KeyedVisit where `keys` is a strict subset of the model values: k4 is configured but never inserted.
let five = ModelValue.first(4)
if !report("KeyedVisit, keys = {k1,k2,k3} of Key = {k1..k4}", KeyedVisit<ModelValue>.self,
       .init(keys: Set(five.prefix(3))), keys: five) { failures += 1 }

// A star: seed k1 reaches k2...k5, which are interchangeable; k1 is not.
let star = ModelValue.first(5)
if !report("KeyedReach, star k1 -> {k2..k5}", KeyedReach<ModelValue>.self,
       .init(successors: [star[0]: Set(star.dropFirst())], seeds: [star[0]]), keys: star) { failures += 1 }

// A diamond with a tail: k2 and k3 are interchangeable; k1, k4 and k5 are each distinguished.
let d = ModelValue.first(5)
let diamond = KeyedReach<ModelValue>.Configuration(
    successors: [d[0]: [d[1], d[2]], d[1]: [d[3]], d[2]: [d[3]], d[3]: [d[4]]], seeds: [d[0]])
if !report("KeyedReach, diamond k1 -> {k2,k3} -> k4 -> k5", KeyedReach<ModelValue>.self, diamond, keys: d) { failures += 1 }

// The unsound case the derivation avoids: forcing Permutations(Key) on the diamond.
if !report("KeyedReach, diamond with Permutations(Key) forced", KeyedReach<ModelValue>.self, diamond, keys: d,
       group: permutations(preserving: [d]), expectSound: false) { failures += 1 }

print(failures == 0 ? "probe: all results as expected" : "probe: \(failures) unexpected results")
if failures != 0 { fatalError("unexpected results") }
