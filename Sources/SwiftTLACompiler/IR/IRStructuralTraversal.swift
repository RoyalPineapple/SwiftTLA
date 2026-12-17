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

typealias IRStructuralExpression = (IRExpr, IRStructuralScope, IRStructuralRole) throws -> IRExpr
typealias IRStructuralObserver = (IRStructuralNode, IRStructuralScope) throws -> Void
