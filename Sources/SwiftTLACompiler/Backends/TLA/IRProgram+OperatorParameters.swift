import SwiftTLA
/// How the export writes a definition with operator parameters as its author did.
///
/// The type checker specialises a higher-order definition once per callback, and the Swift emitter runs those
/// specialisations. The export writes them back as one definition whose header names each operator parameter,
/// `ReduceSet(op(_, _), set, base) == ...`, with `op(x, y)` where the body called it, and a `LAMBDA` or an operator
/// name at each call: `ReduceSet(LAMBDA x, y : (x + y), {1, 2}, 0)`.
///
/// - A function with a `signature` is an instance of a definition that declares operator parameters. Its instances
///   differ only in the callback, so their texts are equal and the export writes one definition for all of them.
///   TLA+ does not allow a `RECURSIVE` operator with an operator parameter, so such a definition is not recursive.
/// - An enclosed function is an instance of a local (LET) operator that calls an operator parameter of the
///   definition around it. The export writes it in a LET at the top of that definition (`owners`), where the
///   parameter is in scope, reading the values it captures from that definition's parameters
///   (`LocalDefinitionPlacement`). Only the owner and the local itself call it.
/// - A `lambdas` function is an instance of a `LAMBDA`. The export writes its body at each call, as the `LAMBDA`.
///
/// The resolver builds this only when every higher-order function of the program fits one of these forms;
/// otherwise the export keeps one function per callback.
struct OperatorParameterExport: Sendable, Equatable {
    enum Slot: Sendable, Equatable {
        /// The next of the function's own value parameters.
        case value
        case `operator`(OperatorID, arity: Int)
    }

    /// The declared parameters, in order, of each function whose operator declares an operator parameter.
    var signatures: [ResolvedFunctionID: [Slot]] = [:]
    /// For each function, the functions its body calls through one of its operator parameters, and that parameter.
    var parameterCalls: [ResolvedFunctionID: [ResolvedFunctionID: OperatorID]] = [:]
    /// For each function, each function with a signature that it calls, and the caller's operator parameter it
    /// passes for each operator parameter of the callee.
    var forwarded: [ResolvedFunctionID: [ResolvedFunctionID: [OperatorID: OperatorID]]] = [:]
    /// For each function with a signature, the instance of the operator that each operator parameter stands for.
    var arguments: [ResolvedFunctionID: [OperatorID: ResolvedFunctionID]] = [:]
    /// The number of value parameters that the author declared; the parameters after them carry captured values.
    var ownParameterCounts: [ResolvedFunctionID: Int] = [:]
    /// The number of a function's last parameters that carry values captured by its callbacks. The export drops them:
    /// a `LAMBDA` reads those values where it is written.
    var callbackCaptureCounts: [ResolvedFunctionID: Int] = [:]
    /// Instances of a `LAMBDA`.
    var lambdas: Set<ResolvedFunctionID> = []
    /// For each enclosed function, the function with a signature whose definition holds it in a LET.
    var owners: [ResolvedFunctionID: ResolvedFunctionID] = [:]
    /// For each enclosed function, the owner's parameter that each value it captures is read from.
    var capturedBinders: [ResolvedFunctionID: [BinderID]] = [:]
    /// The author's name of each enclosed function's local operator.
    var localNames: [ResolvedFunctionID: String] = [:]
    /// The author's name of each operator parameter.
    var parameterNames: [OperatorID: String] = [:]

    func parameterName(_ id: OperatorID) throws -> String {
        guard let name = parameterNames[id] else {
            throw CompiledValueType.diagnostic("rendering.operatorParameter", "missing operator parameter name \(id.ordinal)")
        }
        return name
    }
}
