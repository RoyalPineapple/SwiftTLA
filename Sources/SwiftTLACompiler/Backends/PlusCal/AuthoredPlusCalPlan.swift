import SwiftTLA

internal struct CompiledAuthoredPlusCalAlgorithmPlan: Sendable {
    /// Control identity precedes PlusCal rendering and identifier normalization.
    let algorithmName: String
    let name: String
    let sequentialFairness: SequentialAlgorithmFairness
    let shared: [CompiledAuthoredPlusCalState]
    let procedures: [CompiledAuthoredPlusCalProcedure]
    let processes: [CompiledAuthoredPlusCalProcess]
    let sequentialSteps: [CompiledAuthoredPlusCalStep]
    let properties: [CompiledPropertyLayout]
    let translatorOwnedPropertyNames: Set<String>

    /// A finite body or an explicit transfer to Done keeps the translator's terminal stutter.
    /// The translator omits it if any process consists solely of a literal `while (TRUE)`
    /// and there is no explicit transfer to Done.
    func translatorDeclaresTermination(layout: DeclTable) -> Bool {
        let bodies = processes.isEmpty ? [sequentialSteps] : processes.map(\.steps)
        let hasEndlessWhile = bodies.contains { steps in
            steps.count == 1 && steps[0].loopCondition?.operation == .value(.boolean(true))
        }
        if !hasEndlessWhile { return true }

        var pending = (bodies + procedures.map(\.steps)).flatMap { $0.flatMap(\.statements) }
        while let statement = pending.popLast() {
            switch statement {
            case .goto(let target) where layout.controlLocation(target)?.formalName == "Done":
                return true
            case .letBinding(_, _, let body), .with(_, _, let body):
                pending.append(contentsOf: body)
            case .ifElse(_, let first, let second), .either(let first, let second):
                pending.append(contentsOf: first)
                pending.append(contentsOf: second)
            default:
                break
            }
        }
        return false
    }
}

internal struct CompiledAuthoredPlusCalState: Sendable {
    enum Initialization: Sendable {
        case expression(IRExpr)
        case memberOf(IRExpr)
    }

    let variable: VariableID
    let initialization: Initialization
}

internal struct CompiledAuthoredPlusCalProcedure: Sendable {
    let id: ProcedureID
    let parameters: [BinderID]
    let parameterVariables: [VariableID]
    let locals: [CompiledAuthoredPlusCalState]
    let steps: [CompiledAuthoredPlusCalStep]
}

internal struct CompiledAuthoredPlusCalProcess: Sendable {
    let name: String
    let binder: BinderID
    let swiftType: String
    let fixedID: IRExpr?
    let domain: IRExpr
    let fairness: AlgorithmFairness
    let fairnessExcludedSteps: Set<ControlLocationID>
    let locals: [CompiledAuthoredPlusCalState]
    let steps: [CompiledAuthoredPlusCalStep]
}

internal struct CompiledAuthoredPlusCalStep: Sendable {
    let label: ControlLocationID
    let statements: [CompiledAuthoredPlusCalStatement]
    let loopCondition: IRExpr?
}

internal struct CompiledAuthoredPlusCalAssignment: Sendable {
    let target: CompiledAuthoredPlusCalLValue
    let value: IRExpr
}

internal indirect enum CompiledAuthoredPlusCalLValue: Sendable {
    case root(VariableID)
    case function(base: CompiledAuthoredPlusCalLValue, key: IRExpr)
    /// One element of a sequence, at a one-based index.
    case element(base: CompiledAuthoredPlusCalLValue, index: IRExpr)
    case field(CompiledAuthoredPlusCalLValue, String)

    enum Member {
        case function(IRExpr)
        case element(IRExpr)
        case field(String)

        var index: IRExpr? {
            switch self {
            case .function(let key), .element(let key): key
            case .field: nil
            }
        }

        func appending(to base: CompiledAuthoredPlusCalLValue,
                       mapIndex: (IRExpr) throws -> IRExpr) rethrows -> CompiledAuthoredPlusCalLValue {
            switch self {
            case .function(let key): .function(base: base, key: try mapIndex(key))
            case .element(let index): .element(base: base, index: try mapIndex(index))
            case .field(let name): .field(base, name)
            }
        }
    }

    var path: (root: VariableID, members: [Member]) {
        var current = self
        var members: [Member] = []
        while true {
            switch current {
            case .root(let variable): return (variable, Array(members.reversed()))
            case .function(let base, let key):
                members.append(.function(key))
                current = base
            case .element(let base, let index):
                members.append(.element(index))
                current = base
            case .field(let base, let name):
                members.append(.field(name))
                current = base
            }
        }
    }

    var expression: IRExpr {
        let path = path
        return path.members.reduce(IRExpr.stateVariable(path.root)) { base, member in
            switch member {
            case .function(let key): .init(operation: .functionApply, children: [base, key])
            case .element(let index): .init(operation: .tupleDynamicAccess, children: [base, index])
            case .field(let name): .recordAccess(base, name)
            }
        }
    }

    func resolvingRead(_ expression: IRExpr) -> Self {
        let path = path
        var read = expression
        var resolved: [(Member, IRExpr?)] = []
        for member in path.members.reversed() {
            resolved.append((member, member.index == nil ? nil : read.children[1]))
            read = read.children[0]
        }
        return resolved.reversed().reduce(.root(path.root)) { base, item in
            let (member, resolvedIndex) = item
            return member.appending(to: base) { resolvedIndex ?? $0 }
        }
    }
}

internal indirect enum CompiledAuthoredPlusCalStatement: Sendable {
    case when(IRExpr)
    case assert(IRExpr)
    case set(target: CompiledAuthoredPlusCalLValue, value: IRExpr)
    case parallel([CompiledAuthoredPlusCalAssignment])
    case letBinding(variable: BinderID, value: IRExpr, [CompiledAuthoredPlusCalStatement])
    case with(variable: BinderID, source: IRExpr, [CompiledAuthoredPlusCalStatement])
    case ifElse(IRExpr, [CompiledAuthoredPlusCalStatement], [CompiledAuthoredPlusCalStatement])
    case either([CompiledAuthoredPlusCalStatement], [CompiledAuthoredPlusCalStatement])
    case goto(ControlLocationID)
    case call(target: ProcedureID, arguments: [IRExpr])
    case `return`
    case skip
}
