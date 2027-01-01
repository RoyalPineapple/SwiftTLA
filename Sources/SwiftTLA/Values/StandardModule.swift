import SwiftTLAFormalStrings

public enum StandardModule: String, Sendable, Hashable, CaseIterable {
  case integers = "Integers"
  case naturals = "Naturals"
  case finiteSets = "FiniteSets"
  case sequences = "Sequences"
  case tlc = "TLC"
  case randomization = "Randomization"

  package var exportedDeclarationNames: Set<String> {
    switch self {
    case .integers: DeclarationNames.integers
    case .naturals: ["Nat"]
    case .finiteSets: DeclarationNames.finiteSets
    case .sequences: DeclarationNames.sequences
    case .tlc: DeclarationNames.tlc
    case .randomization: ["RandomSubset", "RandomSetOfSubsets", "TestRandomSetOfSubsets"]
    }
  }
}

package func canonicalStandardModules(_ modules: [StandardModule]) -> [StandardModule] {
  modules.reduce(into: []) { orderedModules, module in
    if orderedModules.contains(module) == false { orderedModules.append(module) }
  }
}
