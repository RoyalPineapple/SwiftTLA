extension InsideRun.Machine: TerminatingAlgorithm {}
extension InsideRun.Configuration: StepBoundedConfiguration {}

extension InsideRun {
    enum Measurement: Equatable, Sendable {
        case cycle
        case longest(steps: Int, from: Int)
        case pastGuard(steps: Int, from: Int)
    }

    /// The caller already proved fair progress. A remaining cycle prevents a finite bound.
    static func measure(graph: StateGraph, keeping: [Bool], limit: Int) throws -> Measurement {
        let answer = try run(.init(count: graph.count, offsets: graph.offsets, targets: graph.targets,
                                   keeping: keeping, limit: limit))
        switch answer.decision {
        case .cycle: return .cycle
        case .longest: return .longest(steps: answer.steps, from: answer.origin)
        case .pastGuard: return .pastGuard(steps: answer.steps, from: answer.origin)
        case .working: throw GeneratedMachineError.noMatchingSuccessor(reason: "InsideRun ended without a decision")
        }
    }
}
