/// A generated machine for an algorithm that ends: it is made from a configuration and run to its end.
///
/// Every such run is the same three steps: make the machine from its configuration, run it within the
/// configuration's own step limit, read the final state. `run` does them, so a caller cannot pass the
/// wrong limit, and the result is the model's typed `State`. A model adopts it with
/// `extension MyAlgorithm.Machine: TerminatingAlgorithm {}` once its configuration states its step
/// limit (`StepBoundedConfiguration`).
public protocol TerminatingAlgorithm: ConfiguredGeneratedModel where Configuration: StepBoundedConfiguration {
    static func makeMachine(configuration: Configuration) throws -> Self
    mutating func runToCompletion(maximumSteps: Int) throws -> Int
}

/// The configuration of an algorithm that ends: a step limit that no run reaches.
public protocol StepBoundedConfiguration {
    var stepBound: Int { get }
}

extension TerminatingAlgorithm {
    /// Runs the machine from `configuration` to its end and returns its final state.
    public static func run(_ configuration: Configuration) throws -> State {
        var machine = try makeMachine(configuration: configuration)
        _ = try withoutPicking { try machine.runToCompletion(maximumSteps: configuration.stepBound) }
        return machine.state
    }
}

extension ModelDefinition where Machine: TerminatingAlgorithm {
    /// Runs the model's algorithm from `configuration` to its end and returns its final state:
    /// `try SortedMerge.run(.init(left: left, right: right)).output`.
    public static func run(_ configuration: Configuration) throws -> State {
        try Machine.run(configuration)
    }
}

// The algorithms the compiler and the conformance tools run.
extension BipartiteMatching.Machine: TerminatingAlgorithm {}
extension BipartiteMatching.Configuration: StepBoundedConfiguration {}
extension DependencyOrder.Machine: TerminatingAlgorithm {}
extension DependencyOrder.Configuration: StepBoundedConfiguration {}
extension FairComponentVerdict.Machine: TerminatingAlgorithm {}
extension FairComponentVerdict.Configuration: StepBoundedConfiguration {}
extension FairCycleSearch.Machine: TerminatingAlgorithm {}
extension FairCycleSearch.Configuration: StepBoundedConfiguration {}
extension InitializationCertificate.Machine: TerminatingAlgorithm {}
extension InitializationCertificate.Configuration: StepBoundedConfiguration {}
extension LinkedPartition.Machine: TerminatingAlgorithm {}
extension LinkedPartition.Configuration: StepBoundedConfiguration {}
extension PostOrderClosure.Machine: TerminatingAlgorithm {}
extension PostOrderClosure.Configuration: StepBoundedConfiguration {}
extension ShortestTraceSearch.Machine: TerminatingAlgorithm {}
extension ShortestTraceSearch.Configuration: StepBoundedConfiguration {}
extension StronglyConnectedComponents.Machine: TerminatingAlgorithm {}
extension StronglyConnectedComponents.Configuration: StepBoundedConfiguration {}
extension ValueNumbering.Machine: TerminatingAlgorithm {}
extension ValueNumbering.Configuration: StepBoundedConfiguration {}
extension VisibleSymbols.Machine: TerminatingAlgorithm {}
extension VisibleSymbols.Configuration: StepBoundedConfiguration {}

extension ShortestTraceSearch.Configuration {
    /// The search with no goal: it visits every state reachable from `initial`, so a state is reachable
    /// exactly when its `level` is above zero. States numbered from one; `successors[s - 1]` lists the
    /// targets of the edges that leave state `s`.
    package init(successors: [[Int]], initial: [Int]) {
        self.init(stateCount: successors.count,
                  offsets: successors.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(successors.joined()), initial: initial, goal: 0)
    }
}
