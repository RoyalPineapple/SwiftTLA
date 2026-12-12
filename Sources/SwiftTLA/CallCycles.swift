/// Which nodes of a call graph are recursive, and which nodes share a cycle of calls: the one answer to "is this
/// function recursive" for the compiler's call graphs (LET operators, resolved functions, model helpers).
///
/// It is one run of the machine generated from the `StronglyConnectedComponents` model, which TLC checks. A node
/// is recursive when it reaches itself through one or more calls: its component has more than one node, or it calls
/// itself. The nodes on a cycle with a node are the nodes of its component.
package struct CallCycles: Sendable {
    /// For each node, its component, numbered from one in the order the search finished them.
    private let component: [Int]
    /// The nodes of each component in number order, by component number less one.
    private let members: [[Int]]
    /// The nodes that reach themselves through one or more calls.
    package let recursive: Set<Int>

    /// Nodes numbered from zero: `successors[n]` lists the nodes that node `n` calls. A call may repeat and may be
    /// to the node itself.
    package init(successors: [[Int]]) throws {
        let state = try StronglyConnectedComponents.run(.init(successors: successors.map { $0.map { $0 + 1 } }))
        var members = [[Int]](repeating: [], count: state.components)
        for (node, number) in state.component.enumerated() { members[number - 1].append(node) }
        component = state.component
        self.members = members
        recursive = Set(successors.indices.filter { node in
            members[state.component[node] - 1].count > 1 || successors[node].contains(node)
        })
    }

    /// The nodes on a cycle of calls through `node`: `node` first, then the others of its component in number
    /// order. Empty when `node` is not recursive.
    package func cycle(through node: Int) -> [Int] {
        guard recursive.contains(node) else { return [] }
        return [node] + members[component[node] - 1].filter { $0 != node }
    }
}

extension ResolvedFunction {
    /// The functions this function's body and domain guard call, not descending into the called functions.
    var callees: Set<ResolvedFunctionID> {
        Self.calledFunctions(in: [body] + (domainGuard.map { [$0] } ?? []))
    }

    /// The functions called directly by the roots, without visiting the called functions.
    static func calledFunctions(in roots: [CompiledExpression]) -> Set<ResolvedFunctionID> {
        var callees: Set<ResolvedFunctionID> = []
        var pending = roots
        var visited: Set<CompiledExpression> = []
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            if case .call(let callee) = expression.operation { callees.insert(callee) }
            pending += expression.children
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
