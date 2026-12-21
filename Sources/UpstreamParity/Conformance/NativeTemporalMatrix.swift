import ParityModels
import SwiftTLA

package func temporalConformanceRun(
  fairness: TemporalFairnessMode, maximumStates: Int
) throws -> NativeModelRun {
  func run<Machine: StateMachine>(_ initial: [Machine]) throws -> NativeModelRun {
    let file = "Sources/UpstreamParity/ValidationModels/NativeTemporalMatrix.swift"
    let exported = try CheckedGraphSpecification(file: file, declaration: Machine._modelDeclarationName)
    return try NativeModelRun(ReachabilityGraph(initialMachines: initial, maximumStates: maximumStates),
      rendered: exported)
  }
  switch fairness {
  case .none: return try run(UnfairTemporalMatrix.Machine.initialMachines())
  case .weak: return try run(WeaklyFairTemporalMatrix.Machine.initialMachines())
  case .strong: return try run(StronglyFairTemporalMatrix.Machine.initialMachines())
  }
}
