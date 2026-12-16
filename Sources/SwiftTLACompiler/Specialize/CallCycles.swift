import SwiftTLA
/// Which nodes of a call graph are recursive, and which nodes share a cycle of calls: the one answer to "is this
/// function recursive" for the compiler's call graphs (LET operators, resolved functions, model helpers).
///
/// It is one run of the machine generated from the `StronglyConnectedComponents` model, which TLC checks. A node
/// is recursive when it reaches itself through one or more calls: its component has more than one node, or it calls
/// itself. The nodes on a cycle with a node are the nodes of its component.
package struct CallCycles: Sendable {
    private let components: Partition
    /// The nodes that reach themselves through one or more calls.
    package let recursive: Set<Int>

    /// Nodes numbered from zero: `successors[n]` lists the nodes that node `n` calls. A call may repeat and may be
    /// to the node itself.
    package init(successors: [[Int]]) throws {
        let components = try NumberedGraph(successors: successors.map { $0.map(NodeID.init) })
            .stronglyConnectedComponents()
        self.components = components
        recursive = Set(successors.indices.filter { node in
            components.members(of: components.component(of: NodeID(node))).count > 1 || successors[node].contains(node)
        })
    }

    /// The nodes on a cycle of calls through `node`: `node` first, then the others of its component in number
    /// order. Empty when `node` is not recursive.
    package func cycle(through node: Int) -> [Int] {
        guard recursive.contains(node) else { return [] }
        let component = components.component(of: NodeID(node))
        return [node] + components.members(of: component).map(\.index).filter { $0 != node }
    }
}

extension ResolvedFunction {
    /// The functions this function's body and domain guard call, not descending into the called functions.
    var callees: Set<ResolvedFunctionID> {
        Self.calledFunctions(in: [body] + (domainGuard.map { [$0] } ?? []))
    }

    /// The functions called directly by the roots, without visiting the called functions.
    static func calledFunctions(in roots: [IRExpr]) -> Set<ResolvedFunctionID> {
        var callees: Set<ResolvedFunctionID> = []
        var pending = roots
        var visited: Set<IRExpr> = []
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            if case .call(let callee) = expression.operation { callees.insert(callee) }
            expression.forEachStructuralOperand { _, child in pending.append(child) }
        }
        return callees
    }
}

extension CallCycles {
    /// The cycles of calls among resolved functions, numbered by ordinal.
    init(functions: [ResolvedFunction]) throws {
        try self.init(successors: functions.map { $0.callees.map(\.ordinal).sorted() })
    }
}
