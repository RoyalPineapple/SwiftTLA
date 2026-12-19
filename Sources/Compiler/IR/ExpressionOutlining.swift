import SwiftTLA
/// Shares code for repeated scalar expression trees. Evaluation and failure identity stay at each use.
package struct ExpressionOutlining: Sendable {
    package struct Definition: Sendable {
        package let body: IRExpr
        package let inputs: [IRExpr]
        package let bindings: [Binding]
    }

    package struct Binding: Sendable {
        package let value: IRExpr
        package let uses: [IRExpr]
    }

    package private(set) var definitions: [Definition] = []
    package private(set) var uses: [IRExpr: Int] = [:]

    init() {}

    init(roots: [IRExpr], parameters: Set<BinderID>) throws {
        // The distinct trees under the roots are numbered from one, and each operation and type that can
        // be shared gets a code. The generated machine numbers their values.
        struct Code: Hashable {
            let operation: CompiledOperation
            let type: CompiledValueType
        }
        var nodes: [IRExpr] = []
        var numbers: [IRExpr: Int] = [:]
        var work = roots
        while let node = work.popLast() {
            guard numbers[node] == nil else { continue }
            numbers[node] = nodes.count + 1
            nodes.append(node)
            node.forEachStructuralOperand { _, child in work.append(child) }
        }
        var codes: [Code: Int] = [:]
        let code = nodes.map { node -> Int in
            guard node.resultType == .int || node.resultType == .bool else { return 0 }
            switch node.operation {
            case .value(.integer), .value(.boolean), .stateVariable: break
            case .boundValue(let id) where parameters.contains(id): break
            case .add, .subtract, .multiply, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .ifThenElse: break
            default: return 0
            }
            let key = Code(operation: node.operation, type: node.resultType)
            if let existing = codes[key] { return existing }
            codes[key] = codes.count + 1
            return codes.count
        }
        let numbering = try ValueNumbering.run(.init(
            code: code, children: nodes.map { $0.children.compactMap { numbers[$0] } },
            roots: roots.compactMap { numbers[$0] }))
        let counts = numbering.counts
        let costs = numbering.costs
        var values: [IRExpr: Int] = [:]
        var groups = Array(repeating: [IRExpr](), count: counts.count)
        for node in numbering.order {
            values[nodes[node - 1]] = numbering.value[node - 1] - 1
            groups[numbering.value[node - 1] - 1].append(nodes[node - 1])
        }
        // A single primitive or a cheap comparison costs less inline than a new definition.
        for number in groups.indices where counts[number] >= 2 && costs[number] >= 4 {
            let body = groups[number][0]
            var work = [body]
            var inputs: [IRExpr] = []
            var captured: Set<CompiledOperation> = []
            var sites: [Int: [IRExpr]] = [:]
            while let child = work.popLast() {
                if !child.children.isEmpty, let key = values[child] { sites[key, default: []].append(child) }
                switch child.operation {
                case .stateVariable, .boundValue:
                    if captured.insert(child.operation).inserted { inputs.append(child) }
                default: child.forEachStructuralOperand(reversed: true) { _, operand in work.append(operand) }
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
    private static func commonPrefix(of root: IRExpr, numbers: [IRExpr: Int],
                                     sites: [Int: [IRExpr]]) -> [Binding] {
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
