import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA
import SwiftTLACompilerSupport

/// The helper functions a model calls: the `static func` members of the `@TLAModel` declaration whose names
/// `#spec` calls, directly or through another helper.
///
/// A helper is one formal definition. Its body is `let` declarations followed by one returned expression; each
/// closure parameter is an operator parameter. A helper may call itself, directly or through other helpers, as a TLA+
/// `RECURSIVE` operator may, but not through a closure.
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

    /// The static functions declared directly in the model, in declaration order.
    static func staticFunctions(in members: MemberBlockItemListSyntax) -> [FunctionDeclSyntax] {
        members.compactMap { member in
            guard let function = member.decl.as(FunctionDeclSyntax.self),
                  function.modifiers.contains(where: { $0.name.text == "static" }) else { return nil }
            return function
        }
    }

    /// The plain names a syntax tree refers to, in source order, without repeats. A member name (`.count` in
    /// `items.count`) is not a plain name.
    static func referencedNames(in node: some SyntaxProtocol) -> [String] {
        let collector = PlainNameCollector(viewMode: .sourceAccurate)
        collector.walk(node)
        return collector.names
    }

    /// The helpers `closure` calls, directly or through another helper, in the order they are first met. Nothing
    /// is checked: an overloaded name is left out, and a cycle is followed once.
    static func calledFunctions(in members: MemberBlockItemListSyntax, closure: ClosureExprSyntax) -> [FunctionDeclSyntax] {
        let functions = staticFunctions(in: members)
        var byName: [String: FunctionDeclSyntax] = [:]
        for function in functions {
            byName[function.name.sourceIdentifierName] = byName[function.name.sourceIdentifierName] ?? function
        }
        var called: [FunctionDeclSyntax] = []
        var pending = referencedNames(in: closure)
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
        let called = calledFunctions(in: members, closure: closure)
        guard !called.isEmpty else { return .empty }
        let all = staticFunctions(in: members)
        for function in called where all.filter({ $0.name.sourceIdentifierName == function.name.sourceIdentifierName }).count > 1 {
            throw SourceParseDiagnostic(
                message: "Helper function '\(function.name.sourceIdentifierName)' is declared more than once. Give each helper its own name.",
                source: function.name)
        }
        let names = Set(called.map(\.name.sourceIdentifierName))
        let callees = Dictionary(uniqueKeysWithValues: called.map { function in
            (function.name.sourceIdentifierName,
             function.body.map { referencedNames(in: $0).filter(names.contains) } ?? [])
        })
        for function in called { try checkRecursionThroughClosures(function, callees: callees) }
        // Depth-first, callees first. A name met again while it is still open closes a cycle: it is already placed
        // or being placed, so the walk does not enter it again.
        var ordered: [Helper] = []
        var open: [String] = []
        var done = Set<String>()
        func visit(_ function: FunctionDeclSyntax) {
            let name = function.name.sourceIdentifierName
            if done.contains(name) || open.contains(name) { return }
            open.append(name)
            for callee in callees[name] ?? [] {
                guard let declaration = called.first(where: { $0.name.sourceIdentifierName == callee }) else { continue }
                visit(declaration)
            }
            open.removeLast()
            done.insert(name)
            // The helpers of its own cycle are declared with it on the module's RECURSIVE line, not before it.
            let cycleMembers = Set(cycle(through: name, callees: callees))
            ordered.append(Helper(declaration: function, callees: (callees[name] ?? []).filter { !cycleMembers.contains($0) }))
        }
        for function in called { visit(function) }
        return Self(helpers: ordered)
    }

    /// The helpers on a cycle of calls through `name`, in the order the walk meets them, starting with `name`; empty
    /// when `name` does not reach itself.
    static func cycle(through name: String, callees: [String: [String]]) -> [String] {
        func reachable(from start: String) -> [String] {
            var seen: [String] = []
            var pending = callees[start] ?? []
            while !pending.isEmpty {
                let next = pending.removeFirst()
                guard !seen.contains(next) else { continue }
                seen.append(next)
                pending += callees[next] ?? []
            }
            return seen
        }
        let forward = reachable(from: name)
        guard forward.contains(name) else { return [] }
        return [name] + forward.filter { $0 != name && reachable(from: $0).contains(name) }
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
    private static func checkRecursionThroughClosures(_ function: FunctionDeclSyntax,
                                                      callees: [String: [String]]) throws(SourceParseDiagnostic) {
        let name = function.name.sourceIdentifierName
        let members = cycle(through: name, callees: callees)
        guard !members.isEmpty else { return }
        if let parameter = function.signature.parameterClause.parameters.first(where: { closureType($0.type) != nil }) {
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

/// The first reference to a helper of a cycle that is not a direct call: a helper passed as a value, or a call
/// inside a closure.
private final class CycleReferenceCollector: SyntaxVisitor {
    let members: Set<String>
    var rejection: (DeclReferenceExprSyntax, String)?

    init(members: Set<String>, viewMode: SyntaxTreeViewMode) {
        self.members = members
        super.init(viewMode: viewMode)
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.sourceIdentifierName
        guard rejection == nil, members.contains(name),
              node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != node.id else { return .visitChildren }
        let isCallee = node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == node.id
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

private final class PlainNameCollector: SyntaxVisitor {
    var names: [String] = []

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.sourceIdentifierName
        if node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != node.id, !names.contains(name) {
            names.append(name)
        }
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
        calledFunctions(in: members, closure: closure).compactMap(modelExpressionOverload)
    }

    /// The function type of a closure parameter, without attributes such as `@escaping`.
    static func closureType(_ type: TypeSyntax) -> FunctionTypeSyntax? {
        if let attributed = type.as(AttributedTypeSyntax.self) { return closureType(attributed.baseType) }
        if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
            return closureType(only.type)
        }
        return type.as(FunctionTypeSyntax.self)
    }

    private static func modelExpressionOverload(_ function: FunctionDeclSyntax) -> DeclSyntax? {
        let name = function.name.sourceIdentifierName
        guard let result = function.signature.returnClause?.type.trimmedDescription,
              function.signature.effectSpecifiers == nil else { return nil }
        var generics = function.genericParameterClause?.parameters.map { parameter -> String in
            let inherited = parameter.inheritedType.map { $0.trimmedDescription + " & " } ?? ""
            return "\(parameter.name.text): \(inherited)SwiftTLA.TLAValueType"
        } ?? []
        var parameters: [String] = []
        var arguments: [String] = []
        for (position, parameter) in function.signature.parameterClause.parameters.enumerated() {
            guard parameter.ellipsis == nil, parameter.defaultValue == nil,
                  !parameter.type.is(AttributedTypeSyntax.self) || closureType(parameter.type) != nil else { return nil }
            let local = (parameter.secondName ?? parameter.firstName).text
            let spelling = parameter.secondName == nil ? parameter.firstName.text : "\(parameter.firstName.text) \(local)"
            guard let closure = closureType(parameter.type) else {
                parameters.append("\(spelling): some SwiftTLA.TypedExpression<\(parameter.type.trimmedDescription)>")
                arguments.append(".value(\(local).stateExpr)")
                continue
            }
            let resultType = "__HelperResult\(position)"
            generics.append("\(resultType): SwiftTLA.TypedExpression<\(closure.returnClause.type.trimmedDescription)>")
            let inputs = closure.parameters.map { "SwiftTLA.Expr<\($0.type.trimmedDescription)>" }
            parameters.append("\(spelling): (\(inputs.joined(separator: ", "))) -> \(resultType)")
            let binders = (0..<closure.parameters.count).map { "\"__\(name)_\(local)_\($0)\"" }
            let values = zip(binders, closure.parameters).map { binder, input in
                "SwiftTLA.Expr<\(input.type.trimmedDescription)>(SwiftTLA.StateExpr.variable(\(binder)))"
            }
            arguments.append(".operator(.lambda(SwiftTLA.FormalLambda(parameters: [\(binders.joined(separator: ", "))], "
                + "body: \(local)(\(values.joined(separator: ", "))).stateExpr)))")
        }
        let genericClause = generics.isEmpty ? "" : "<\(generics.joined(separator: ", "))>"
        let whereClause = function.genericWhereClause.map { " " + $0.trimmedDescription } ?? ""
        let header = "static func \(name)\(genericClause)(\(parameters.joined(separator: ", "))) -> SwiftTLA.Expr<\(result)>\(whereClause)"
        let call = "SwiftTLA.StateExpr.operatorApplication(.reference(\(String(reflecting: name)), "
            + "arity: \(function.signature.parameterClause.parameters.count)), [\(arguments.joined(separator: ", "))])"
        let overload: DeclSyntax = """
            @_disfavoredOverload
            \(raw: header) {
                SwiftTLA.Expr<\(raw: result)>(\(raw: call))
            }
            """
        return overload
    }
}
