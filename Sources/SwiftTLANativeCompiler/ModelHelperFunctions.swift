import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA
import SwiftTLACompilerSupport

/// The helper functions a model calls: the `static func` members of the `@TLAModel` declaration whose names
/// `#spec` calls, directly or through another helper.
///
/// A helper is one formal definition. Its body is `let` declarations followed by one returned expression; each
/// closure parameter is an operator parameter. A helper cannot recurse: recursion is written as a procedure.
package struct ModelHelperFunctions {
    /// One called helper and the helpers its body calls.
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

    /// Reads the helpers `closure` calls and orders them so that each comes after the helpers it calls.
    ///
    /// Throws when a called name names more than one static function, or when a helper calls itself, directly or
    /// through other helpers.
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
        // Depth-first, callees first. A name met again while it is still open closes a cycle.
        var ordered: [Helper] = []
        var open: [String] = []
        var done = Set<String>()
        func visit(_ function: FunctionDeclSyntax) throws(SourceParseDiagnostic) {
            let name = function.name.sourceIdentifierName
            if done.contains(name) { return }
            if let start = open.firstIndex(of: name) {
                let cycle = (open[start...] + [name]).joined(separator: " -> ")
                throw SourceParseDiagnostic(
                    message: "Helper function '\(name)' calls itself (\(cycle)); helper functions cannot recurse. "
                        + "Write the recursion as a procedure.",
                    source: function.name)
            }
            open.append(name)
            for callee in callees[name] ?? [] {
                guard let declaration = called.first(where: { $0.name.sourceIdentifierName == callee }) else { continue }
                try visit(declaration)
            }
            open.removeLast()
            done.insert(name)
            ordered.append(Helper(declaration: function, callees: callees[name] ?? []))
        }
        for function in called { try visit(function) }
        return Self(helpers: ordered)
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
