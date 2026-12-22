import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    func namedHelpers() throws(SourceParseDiagnostic) -> ModelHelperFunctions {
        let members = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let functions = members.filter { method in
            if process?.turnsByName[method.name.text] != nil { return false }
            // A process function or a procedure awaits steps. A closure parameter of the same name must not make it a helper.
            if method.signature.effectSpecifiers?.asyncSpecifier != nil { return false }
            return method.modifiers.contains { $0.name.text == "static" }
                || (method.signature.returnClause != nil && !method.modifiers.contains { $0.name.text == "mutating" })
        }
        let mutatingHelpers = Dictionary(grouping: members.filter {
            Self.runsAsStatement($0)
                && Self.attribute(named: "Action", in: $0.attributes) == nil
        }) { $0.name.sourceIdentifierName }
        var references = definitionNodes.flatMap { ModelHelperFunctions.referencedNames(in: $0) }
        var visited = Set<String>()
        var index = 0
        while index < references.count {
            let name = references[index]
            index += 1
            guard visited.insert(name).inserted, let methods = mutatingHelpers[name], methods.count == 1,
                  let body = methods.first?.body else { continue }
            references += ModelHelperFunctions.referencedNames(in: body)
        }
        return try ModelHelperFunctions.read(functions, startingAt: references)
    }

    /// A `mutating` method, or one with no result, effects or `static`, which a step calls as a statement.
    static func runsAsStatement(_ method: FunctionDeclSyntax) -> Bool {
        method.modifiers.contains { $0.name.text == "mutating" }
            || method.signature.returnClause == nil && method.signature.effectSpecifiers == nil
                && !method.modifiers.contains { ["static", "class"].contains($0.name.text) }
    }

    /// Overloads and properties may force the gate to allocate a distinct
    /// formal name. The method token identifies its helper across syntax trees.
    func helperName(_ method: FunctionDeclSyntax) throws(SourceParseDiagnostic) -> String {
        let start = method.name.positionAfterSkippingLeadingTrivia.utf8Offset - model.position.utf8Offset
        if let checked = checkedModel?.helpers.first(where: {
            $0.name.swift == method.name.text && $0.span.utf8.lowerBound == start
        }) {
            return checked.name.tla ?? method.name.sourceIdentifierName
        }
        return try Self.spellings(in: method.attributes, acceptsLabel: false).formal ?? method.name.sourceIdentifierName
    }
}

/// Authored actions and turns call helpers on the current Swift value. Only a
/// compiler-scheduled assertion can still read an operator against the entry
/// state. Check its path, including bindings and conditions leading to it.
struct StructHelperCaptures {
    private let byName: [String: Set<String>]

    init(_ definitions: [FormalOperatorDefinition], stateRoots: Set<String>) {
        let direct = Dictionary(uniqueKeysWithValues: definitions.map { definition in
            let inputs = Set(definition.parameters.map(\.name))
            return (definition.name, definition.body.freeVariableNames.subtracting(inputs).intersection(stateRoots))
        })
        let calls = Dictionary(uniqueKeysWithValues: definitions.map { definition in
            (definition.name, definition.body.referencedOperatorNames)
        })
        var captures: [String: Set<String>] = [:]
        for definition in definitions {
            var pending = [definition.name]
            var visited = Set<String>()
            var roots = Set<String>()
            while let name = pending.popLast() {
                guard visited.insert(name).inserted else { continue }
                roots.formUnion(direct[name] ?? [])
                pending.append(contentsOf: calls[name] ?? [])
            }
            if !roots.isEmpty { captures[definition.name] = roots }
        }
        byName = captures
    }

    typealias Conflict = (helper: String, field: String)

    func reorderedAssertionRead(in statements: [AlgorithmStatementModel]) -> Conflict? {
        guard !byName.isEmpty else { return nil }
        var paths = [(statements, Set<String>(), nil as Conflict?)]
        while let (statements, previousWrites, earlierRead) = paths.popLast() {
            var writes = previousWrites
            var stale = earlierRead
            for (index, statement) in statements.enumerated() {
                let expressions: [StateExpr]
                let targets: [String]
                let branches: [[AlgorithmStatementModel]]
                switch statement {
                case .set(let target, let value):
                    (expressions, targets, branches) = ([target.assigning(value)], [target.root], [])
                case .parallel(let assignments):
                    (expressions, targets, branches) = (assignments.map { $0.target.assigning($0.value) },
                        assignments.map(\.target.root), [])
                case .when(let condition, _, _), .assert(let condition):
                    (expressions, targets, branches) = ([condition], [], [])
                case .letBinding(_, let value, let body), .with(_, let value, let body), .choose(_, let value, let body):
                    (expressions, targets, branches) = ([value], [], [body])
                case .ifElse(let condition, let yes, let no):
                    (expressions, targets, branches) = ([condition], [], [yes, no])
                case .either(let first, let second):
                    (expressions, targets, branches) = ([], [], [first, second])
                case .call(_, let arguments):
                    (expressions, targets, branches) = (arguments, [], [])
                case .rejected, .goto, .return, .stop, .skip:
                    (expressions, targets, branches) = ([], [], [])
                }
                if stale == nil, !writes.isEmpty {
                    search: for expression in expressions {
                        for name in expression.referencedOperatorNames.sorted() {
                            if let field = byName[name]?.intersection(writes).min() {
                                stale = (name, field)
                                break search
                            }
                        }
                    }
                }
                if case .assert = statement, let stale { return stale }
                writes.formUnion(targets)
                guard !branches.isEmpty else { continue }
                let suffix = statements.dropFirst(index + 1)
                paths += branches.reversed().map { ($0 + suffix, writes, stale) }
                break
            }
        }
        return nil
    }
}
