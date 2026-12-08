/// Shares code for repeated scalar expression trees. Evaluation and failure identity stay at each use.
package struct ExpressionOutlining: Sendable {
    package struct Definition: Sendable {
        package let body: CompiledExpression
        package let inputs: [CompiledExpression]
        package let bindings: [Binding]
    }

    package struct Binding: Sendable {
        package let value: CompiledExpression
        package let uses: [CompiledExpression]
    }

    package private(set) var definitions: [Definition] = []
    package private(set) var uses: [CompiledExpression: Int] = [:]

    init() {}

    init(roots: [CompiledExpression], parameters: Set<BinderID>) {
        struct Key: Hashable {
            let operation: CompiledOperation
            let type: CompiledValueType
            let children: [Int]
        }
        var numbers: [Key: Int] = [:]
        var values: [CompiledExpression: Int] = [:]
        var visited: Set<CompiledExpression> = []
        var groups: [[CompiledExpression]] = []
        var costs: [Int] = []
        var counts: [Int] = []
        var pending = roots.reversed().map { ($0, false) }
        while let (node, expanded) = pending.popLast() {
            if !expanded {
                if !visited.insert(node).inserted {
                    if let number = values[node] { counts[number] += 1 }
                    continue
                }
                pending.append((node, true))
                pending.append(contentsOf: node.children.reversed().map { ($0, false) })
                continue
            }
            guard node.resultType == .int || node.resultType == .bool else { continue }
            switch node.operation {
            case .value(.integer), .value(.boolean), .stateVariable: break
            case .boundValue(let id) where parameters.contains(id): break
            case .add, .subtract, .multiply, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .ifThenElse: break
            default: continue
            }
            let children = node.children.compactMap { values[$0] }
            guard children.count == node.children.count else { continue }
            let key = Key(operation: node.operation, type: node.resultType, children: children)
            let number: Int
            if let existing = numbers[key] {
                number = existing
            } else {
                number = groups.count
                numbers[key] = number
                groups.append([])
                counts.append(0)
                costs.append(children.reduce(children.isEmpty ? 0 : 1) { min(4, $0 + costs[$1]) })
            }
            values[node] = number
            groups[number].append(node)
            counts[number] += 1
        }
        // A single primitive or a cheap comparison costs less inline than a new definition.
        for number in groups.indices where counts[number] >= 2 && costs[number] >= 4 {
            let body = groups[number][0]
            var work = [body]
            var inputs: [CompiledExpression] = []
            var captured: Set<CompiledOperation> = []
            var sites: [Int: [CompiledExpression]] = [:]
            while let child = work.popLast() {
                if !child.children.isEmpty, let key = values[child] { sites[key, default: []].append(child) }
                switch child.operation {
                case .stateVariable, .boundValue:
                    if captured.insert(child.operation).inserted { inputs.append(child) }
                default: work.append(contentsOf: child.children.reversed())
                }
            }
            guard !inputs.isEmpty else { continue }
            for site in groups[number] { uses[site] = definitions.count }
            definitions.append(.init(body: body, inputs: inputs, bindings: Self.commonPrefix(
                of: body, numbers: values, sites: sites)))
        }
    }

    /// Bind common arithmetic in evaluation order. Stop at a branch or an earlier unshared
    /// arithmetic operation, since evaluating a later operation first could change the failure.
    private static func commonPrefix(of root: CompiledExpression, numbers: [CompiledExpression: Int],
                                     sites: [Int: [CompiledExpression]]) -> [Binding] {
        var pending = [(root, false)]
        var bindings: [Binding] = []
        var bound: Set<Int> = []
        while let (node, expanded) = pending.popLast() {
            if !expanded {
                pending.append((node, true))
                let children = node.operation == .ifThenElse ? node.children.prefix(1) : node.children[...]
                pending.append(contentsOf: children.reversed().map { ($0, false) })
                continue
            }
            switch node.operation {
            case .ifThenElse: return bindings
            case .add, .subtract, .multiply:
                guard let number = numbers[node], let uses = sites[number], uses.count > 1 else { return bindings }
                if bound.insert(number).inserted { bindings.append(.init(value: node, uses: uses)) }
            default: break
            }
        }
        return bindings
    }
}
