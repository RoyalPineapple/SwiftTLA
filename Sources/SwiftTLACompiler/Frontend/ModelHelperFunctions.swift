import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The helper functions a model calls directly or through another helper.
///
/// A helper is one formal definition. Its body takes an optional leading local function, then `let` declarations
/// and a returned expression. A closure parameter is an operator parameter. A helper may call itself, directly or
/// through other helpers, as a TLA+ `RECURSIVE` operator may, but not through a closure.
package struct ModelHelperFunctions {
    /// One called helper and the helpers its body calls outside its own cycle of recursion.
    package struct Helper {
        package let declaration: FunctionDeclSyntax
        package let callees: [String]
        package var name: String { declaration.name.sourceIdentifierName }
    }

    /// The called helpers, each after the helpers it calls.
    package let helpers: [Helper]

    package static let empty = Self(helpers: [])

    /// The unqualified and `Self`-qualified names a syntax tree refers to, in source order, without repeats.
    static func referencedNames(in node: some SyntaxProtocol) -> [String] {
        let collector = HelperNameCollector(viewMode: .sourceAccurate)
        collector.walk(node)
        return collector.names
    }

    static func selfMember(in expression: ExprSyntax) -> DeclReferenceExprSyntax? {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.Self) else { return nil }
        return member.declName
    }

    static func instanceMember(in expression: ExprSyntax) -> DeclReferenceExprSyntax? {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return nil }
        return member.declName
    }

    /// The helpers `closure` calls, directly or through another helper, in the order they are first met. Nothing
    /// is checked: an overloaded name is left out, and a cycle is followed once.
    static func calledFunctions(in members: MemberBlockItemListSyntax, startingAt names: [String]) -> [FunctionDeclSyntax] {
        calledFunctions(HelperFunctionSyntax.staticFunctions(in: members), startingAt: names)
    }

    private static func calledFunctions(_ functions: [FunctionDeclSyntax], startingAt names: [String]) -> [FunctionDeclSyntax] {
        var byName: [String: FunctionDeclSyntax] = [:]
        for function in functions {
            byName[function.name.sourceIdentifierName] = byName[function.name.sourceIdentifierName] ?? function
        }
        var called: [FunctionDeclSyntax] = []
        var pending = names
        var seen = Set<String>()
        while !pending.isEmpty {
            let name = pending.removeFirst()
            guard seen.insert(name).inserted, let function = byName[name] else { continue }
            called.append(function)
            if let body = function.body { pending += referencedNames(in: body) }
        }
        return called
    }

    /// Reads the helpers `closure` calls and orders them so that each comes after the helpers it calls. A helper on a
    /// cycle of calls (direct or mutual recursion) comes after the helpers it calls outside the cycle.
    ///
    /// A helper may recurse, as a TLA+ `RECURSIVE` operator may: nothing proves that the recursion ends, and the
    /// machine stops a runaway recursion at the evaluation depth limit. Throws when a called name names more than
    /// one static function, or when a helper recurses through a closure.
    package static func read(in members: MemberBlockItemListSyntax, closure: ClosureExprSyntax) throws(SourceParseDiagnostic) -> Self {
        try read(in: members, startingAt: referencedNames(in: closure))
    }

    static func read(in members: MemberBlockItemListSyntax, startingAt names: [String]) throws(SourceParseDiagnostic) -> Self {
        try read(HelperFunctionSyntax.staticFunctions(in: members), startingAt: names)
    }

    static func read(_ all: [FunctionDeclSyntax], startingAt names: [String]) throws(SourceParseDiagnostic) -> Self {
        let called = calledFunctions(all, startingAt: names)
        guard !called.isEmpty else { return .empty }
        for function in called where all.filter({ $0.name.sourceIdentifierName == function.name.sourceIdentifierName }).count > 1 {
            throw SourceParseDiagnostic(
                message: "Helper function '\(function.name.sourceIdentifierName)' is declared more than once. Give each helper its own name.",
                source: function.name)
        }
        // Helpers are numbered by their position in `called`, and so are their callees.
        let numbers = Dictionary(uniqueKeysWithValues: called.enumerated().map { ($1.name.sourceIdentifierName, $0) })
        let callees = called.map { function in function.body.map { referencedNames(in: $0).compactMap { numbers[$0] } } ?? [] }
        let cycles: CallCycles
        do {
            cycles = try CallCycles(successors: callees)
        } catch {
            throw SourceParseDiagnostic(
                message: "Internal compiler error: the cycles of helper calls could not be computed (\(error)).",
                source: called[0].name)
        }
        for (number, function) in called.enumerated() {
            let cycle = cycles.cycle(through: number).map { called[$0].name.sourceIdentifierName }
            try checkRecursionThroughClosures(function, cycle: cycle)
        }
        // Depth-first, callees first. A helper met again while it is still open closes a cycle: it is already placed
        // or being placed, so the walk does not enter it again.
        var ordered: [Helper] = []
        var open: [Int] = []
        var done = Set<Int>()
        func visit(_ number: Int) {
            if done.contains(number) || open.contains(number) { return }
            open.append(number)
            for callee in callees[number] { visit(callee) }
            open.removeLast()
            done.insert(number)
            // The helpers of its own cycle are declared with it on the module's RECURSIVE line, not before it.
            let cycleMembers = Set(cycles.cycle(through: number))
            ordered.append(Helper(declaration: called[number],
                                  callees: callees[number].filter { !cycleMembers.contains($0) }
                                      .map { called[$0].name.sourceIdentifierName }))
        }
        for number in called.indices { visit(number) }
        return Self(helpers: ordered)
    }

    static func recursionThroughClosureRule(_ name: String, cycle: [String], reason: String) -> String {
        "Helper function '\(name)' recurses through a closure (\((cycle + [name]).joined(separator: " -> "))): \(reason); "
            + "native specialization exceeds the compiler limit when a helper calls itself through a callback, and a "
            + "TLA+ RECURSIVE operator takes no operator parameter. Give the recursive helpers value parameters only, "
            + "and call them directly."
    }

    /// A recursive helper takes no closure, passes no helper of its cycle as a callback, and calls no helper of its
    /// cycle from inside a closure. The type checker specialises a helper once for each callback it receives; through
    /// a callback, a recursion would ask for a new specialisation at every call.
    /// `members` is the cycle of calls through the helper (`CallCycles.cycle(through:)`), empty when it does not recurse.
    private static func checkRecursionThroughClosures(_ function: FunctionDeclSyntax,
                                                      cycle members: [String]) throws(SourceParseDiagnostic) {
        let name = function.name.sourceIdentifierName
        guard !members.isEmpty else { return }
        if let parameter = function.signature.parameterClause.parameters.first(where: { HelperFunctionSyntax.closureType($0.type) != nil }) {
            let local = (parameter.secondName ?? parameter.firstName).text
            throw SourceParseDiagnostic(
                message: recursionThroughClosureRule(name, cycle: members, reason: "it takes the closure parameter '\(local)'"),
                source: parameter)
        }
        guard let body = function.body else { return }
        let collector = CycleReferenceCollector(members: Set(members), viewMode: .sourceAccurate)
        collector.walk(body)
        if let (reference, reason) = collector.rejection {
            throw SourceParseDiagnostic(message: recursionThroughClosureRule(name, cycle: members, reason: reason), source: reference)
        }
    }
}

/// The names a local function declaration or its containing function's parameters shadow in this block.
private func helperShadowedNames(in block: CodeBlockSyntax) -> Set<String> {
    let locals = block.statements.compactMap { $0.item.as(FunctionDeclSyntax.self)?.name.sourceIdentifierName }
    let inputs = block.parent?.as(FunctionDeclSyntax.self)?.signature.parameterClause.parameters.map {
        ($0.secondName ?? $0.firstName).sourceIdentifierName
    } ?? []
    return Set(locals + inputs)
}

/// The first reference to a helper of a cycle that is not a direct call: a helper passed as a value, or a call
/// inside a closure.
private final class CycleReferenceCollector: SyntaxVisitor {
    let members: Set<String>
    var rejection: (DeclReferenceExprSyntax, String)?
    private var scopes: [Set<String>] = []

    init(members: Set<String>, viewMode: SyntaxTreeViewMode) {
        self.members = members
        super.init(viewMode: viewMode)
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(helperShadowedNames(in: node))
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockSyntax) { scopes.removeLast() }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.sourceIdentifierName
        guard rejection == nil, members.contains(name) else { return .visitChildren }
        let reference: ExprSyntax
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            guard ModelHelperFunctions.selfMember(in: ExprSyntax(member)) != nil
                || ModelHelperFunctions.instanceMember(in: ExprSyntax(member)) != nil else { return .visitChildren }
            reference = ExprSyntax(member)
        } else {
            guard !scopes.contains(where: { $0.contains(name) }) else { return .visitChildren }
            reference = ExprSyntax(node)
        }
        let isCallee = reference.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == reference.id
        if !isCallee {
            rejection = (node, "it passes '\(name)' as a callback")
        } else if Self.isInsideClosure(node) {
            rejection = (node, "it calls '\(name)' inside a closure")
        }
        return .visitChildren
    }

    /// Whether a closure encloses `node`. A helper is a member of the model, never inside a closure itself.
    private static func isInsideClosure(_ node: some SyntaxProtocol) -> Bool {
        var parent = node.parent
        while let current = parent {
            if current.is(ClosureExprSyntax.self) { return true }
            if current.is(FunctionDeclSyntax.self) { return false }
            parent = current.parent
        }
        return false
    }
}

private final class HelperNameCollector: SyntaxVisitor {
    var names: [String] = []
    private var scopes: [Set<String>] = []

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(helperShadowedNames(in: node))
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockSyntax) { scopes.removeLast() }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.sourceIdentifierName
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            guard ModelHelperFunctions.selfMember(in: ExprSyntax(member)) != nil
                || ModelHelperFunctions.instanceMember(in: ExprSyntax(member)) != nil else { return .visitChildren }
        } else {
            guard !scopes.contains(where: { $0.contains(name) }) else { return .visitChildren }
        }
        if !names.contains(name) { names.append(name) }
        return .visitChildren
    }
}

// MARK: - The overloads #spec type-checks against

extension ModelHelperFunctions {
    /// For each called helper, the overload that a call in `#spec` resolves to: each value parameter is a typed
    /// model expression, each closure takes and returns typed model expressions, and the result is a typed model
    /// expression.
    ///
    /// The macro compiles the call from its syntax; the overload exists so that Swift accepts the call. At run
    /// time it builds the same call, `Name(args)` with a `LAMBDA` for each closure. A helper whose signature has
    /// no such overload gets none; the parse reports it.
    package static func modelExpressionOverloads(in members: MemberBlockItemListSyntax, closure: ClosureExprSyntax) -> [DeclSyntax] {
        calledFunctions(in: members, startingAt: referencedNames(in: closure)).compactMap { HelperFunctionSyntax.modelExpressionOverload($0) }
    }

}
