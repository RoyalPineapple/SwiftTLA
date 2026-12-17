import SwiftTLA

/// A structural occurrence belongs to its enclosing declaration and lexical binders.
struct IRStructuralScope {
    enum Owner {
        case program
        case action(ActionID)
        case property(PropertyID)
        case scenario(String)
        case refinement(String)
        case function(ResolvedFunctionID)
        case sequential
        case process(Int)
        case procedure(ProcedureID)
    }

    indirect enum Bindings {
        case none
        case binding(BinderID, Bindings)
    }

    let owner: Owner
    let bindings: Bindings

    init(_ owner: Owner = .program, bindings: Bindings = .none) {
        self.owner = owner
        self.bindings = bindings
    }

    func binding(_ binder: BinderID) -> Self {
        .init(owner, bindings: .binding(binder, bindings))
    }

    func binding(_ binders: some Sequence<BinderID>) -> Self {
        binders.reduce(self) { $0.binding($1) }
    }
}

enum IRStructuralRole {
    case initializer
    case domain
    case argument
    case condition
    case value
    case assignmentValue(VariableID)
    case assignmentIndex
    case view
    case postcondition
    case fairnessProjection
    case fairnessPreserved
    case refinementMapping
    case replacement
    case functionBody
    case functionGuard
}

enum IRStructuralNode {
    case action(CompiledAction)
    case actionDestination(VariableID)
    case actionBinder(BinderID)
    case plusCalDestination(VariableID)
    case plusCalProcedure(ProcedureID)
    case plusCalStep(ControlLocationID)
    case plusCalTransfer(ControlLocationID)
    case plusCalCall(ProcedureID, argumentCount: Int)
}

/// Reading visits each occurrence and returns existing storage. Only rewrites build new values.
enum IRStructuralMode {
    case read, rewrite

    func assemble<Value>(_ original: Value, _ rebuild: () -> Value) -> Value {
        switch self {
        case .read: original
        case .rewrite: rebuild()
        }
    }

    func map<Value>(_ values: [Value], _ visit: (Value) throws -> Value) rethrows -> [Value] {
        switch self {
        case .read:
            for value in values { _ = try visit(value) }
            return values
        case .rewrite:
            return try values.map(visit)
        }
    }

    func mapValues<Key: Hashable, Value>(
        _ values: [Key: Value], _ visit: (Value) throws -> Value
    ) rethrows -> [Key: Value] {
        switch self {
        case .read:
            for value in values.values { _ = try visit(value) }
            return values
        case .rewrite:
            return try values.mapValues(visit)
        }
    }
}

/// A node provides ordered children and the constructor that gives those children their roles.
/// The driver has no action or statement cases, and visits children even on unselected branches.
enum IRStructuralChildren<Node> {
    case leaf(() -> Node)
    case branch([Node], IRStructuralScope, ([Node]) -> Node)
    case branches([Node], [Node], IRStructuralScope, ([Node], [Node]) -> Node)

    private enum Work {
        case visit(Node, IRStructuralScope)
        case finish(Int, ([Node]) -> Node)
    }

    static func walk(
        _ roots: [Node], scope: IRStructuralScope, mode: IRStructuralMode,
        _ describe: (Node, IRStructuralScope) throws -> Self
    ) rethrows -> [Node] {
        var pending = roots.reversed().map { Work.visit($0, scope) }
        var results: [Node] = []

        func enqueue(_ children: [Node], _ childScope: IRStructuralScope, _ build: @escaping ([Node]) -> Node) {
            if mode == .rewrite { pending.append(.finish(children.count, build)) }
            pending.append(contentsOf: children.reversed().map { .visit($0, childScope) })
        }

        while let task = pending.popLast() {
            switch task {
            case .visit(let node, let scope):
                switch try describe(node, scope) {
                case .leaf(let build):
                    if mode == .rewrite { results.append(build()) }
                case .branch(let children, let childScope, let build):
                    enqueue(children, childScope, build)
                case .branches(let first, let second, let childScope, let build):
                    enqueue(first + second, childScope) { children in
                        build(Array(children.prefix(first.count)), Array(children.dropFirst(first.count)))
                    }
                }
            case .finish(let arity, let build):
                let children = Array(results.suffix(arity))
                results.removeLast(arity)
                results.append(build(children))
            }
        }
        return mode == .read ? roots : results
    }
}

typealias IRStructuralExpression = (IRExpr, IRStructuralScope, IRStructuralRole) throws -> IRExpr
typealias IRStructuralObserver = (IRStructuralNode, IRStructuralScope) throws -> Void
