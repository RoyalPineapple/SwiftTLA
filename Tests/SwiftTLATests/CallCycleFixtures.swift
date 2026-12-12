/// The hand-written "is this node recursive" searches that `CallCycles` replaced, over nodes numbered from
/// zero: `successors[n]` lists the nodes `n` calls. They are kept here only as the witnesses the adapter is
/// compared with.
enum HandWrittenCallCycles {
    /// Whether `target` is reached from `start` through one or more calls. `CompiledLowerer` (LET operators,
    /// through one `ShortestTraceSearch` per operator before that), `ProgramResolver.operatorParameterExport`
    /// (definitions with an operator parameter) and `CompiledProgram.localDefinitionPlacement` each wrote this
    /// depth-first search.
    static func reaches(_ target: Int, from start: Int, successors: [[Int]]) -> Bool {
        var pending = successors[start]
        var visited: Set<Int> = []
        while let current = pending.popLast() {
            if current == target { return true }
            if visited.insert(current).inserted { pending += successors[current] }
        }
        return false
    }

    /// A node is recursive when it reaches itself through one or more calls.
    static func recursive(_ successors: [[Int]]) -> Set<Int> {
        Set(successors.indices.filter { reaches($0, from: $0, successors: successors) })
    }

    /// `localDefinitionPlacement`'s test for mutual recursion: some callee other than the node itself reaches it.
    static func reachedAgainThroughAnother(_ node: Int, successors: [[Int]]) -> Bool {
        Set(successors[node]).subtracting([node]).contains { reaches(node, from: $0, successors: successors) }
    }

    /// `ModelHelperFunctions.cycle(through:callees:)`: the nodes on a cycle of calls through `node`, starting with
    /// `node`, in the order a breadth-first walk from it meets them; empty when `node` does not reach itself.
    static func cycle(through node: Int, successors: [[Int]]) -> [Int] {
        func reachable(from start: Int) -> [Int] {
            var seen: [Int] = []
            var pending = successors[start]
            while !pending.isEmpty {
                let next = pending.removeFirst()
                guard !seen.contains(next) else { continue }
                seen.append(next)
                pending += successors[next]
            }
            return seen
        }
        let forward = reachable(from: node)
        guard forward.contains(node) else { return [] }
        return [node] + forward.filter { $0 != node && reachable(from: $0).contains(node) }
    }
}
