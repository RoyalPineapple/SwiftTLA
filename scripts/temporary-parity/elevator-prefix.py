from pathlib import Path
import sys

path = Path(sys.argv[1]) / 'Sources/PortChecker/NativeCommand.swift'
source = path.read_text()
anchor = '                let renderStartedAt = DispatchTime.now().uptimeNanoseconds\n'
assert source.count(anchor) == 1
replacement = '''                if id == "elevator-safety-large" {
                    try compareElevatorPrefix(scenario, limit: options.maximumStates)
                    continue
                }
''' + anchor
source = source.replace(anchor, replacement)
source += '''
// Temporary parity probe. This is the existing scenario test's streaming search
// with an additional edge count so both pinned revisions can be compared.
private func compareElevatorPrefix(_ scenario: some ModelValidationScenario, limit: Int) throws {
    let initial = try scenario.initialMachines()
    guard initial.count == 390_625,
          try scenario.checkPublicActions().allSatisfy({ $0.verdict == .passed }),
          scenario.checking.checkDeadlock,
          Set(scenario.checking.properties.compactMap({ scenario.formalPropertyNames[$0] })) == ["TypeInvariant", "SafetyInvariant"] else {
        throw ExplorationError.configurationMismatch
    }
    let fairness = try scenario.fairnessConditions(on: initial[0])
    var starts = 0
    var states = 0
    var edges = 0
    do {
        _ = try scenario.runValidation(initialMachines: initial, maximumStates: limit,
            checking: scenario.checking, stopOnViolation: true, stopOnReachability: false, fairness: fairness) { event in
                switch event {
                case .state(_, _, let isInitial, _, _):
                    states += 1
                    if isInitial { starts += 1 }
                case .edge: edges += 1
                case .invariantFailure, .temporalSafetyProbeFailure, .deadlock, .evaluationFailure:
                    throw ExplorationError.configurationMismatch
                case .reachability: break
                }
            }
        throw ExplorationError.configurationMismatch
    } catch ExplorationError.stateLimitExceeded(let reached) where reached == limit {
        guard starts == initial.count, states == limit else { throw ExplorationError.configurationMismatch }
        print("PARITY_PREFIX starts=\\(starts) states=\\(states) edges=\\(edges) TypeInvariant=undetermined SafetyInvariant=undetermined deadlock=undetermined")
    }
}
'''
path.write_text(source)
