import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    func namedHelpers() throws(SourceParseDiagnostic) -> ModelHelperFunctions {
        let members = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let procedureTurnNames = Set(procedures.flatMap { $0.turns.map(\.swiftName) })
        let functions = members.filter { method in
            let name = method.name.sourceIdentifierName
            if process?.names.contains(name) == true || procedureTurnNames.contains(name) { return false }
            // A process function or a procedure awaits steps. A closure parameter of the same name must not make it a helper.
            if method.signature.effectSpecifiers?.asyncSpecifier != nil { return false }
            return method.modifiers.contains { $0.name.text == "static" }
                || (method.signature.returnClause != nil && !method.modifiers.contains { $0.name.text == "mutating" })
        }
        let mutatingHelpers = Dictionary(grouping: members.filter {
            $0.modifiers.contains { $0.name.text == "mutating" }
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
}

extension ParserSession {
    static func structHelperName(_ function: FunctionDeclSyntax) throws(SourceParseDiagnostic) -> String {
        let attributes = function.attributes.compactMap { $0.as(AttributeSyntax.self) }
            .filter { SourceDeclarationTypes.attributeName($0) == "TLAName" }
        guard let attribute = attributes.first else { return function.name.sourceIdentifierName }
        guard attributes.count == 1, let arguments = attribute.arguments?.as(LabeledExprListSyntax.self),
              arguments.count == 1, let argument = arguments.first, argument.label == nil,
              let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty else {
            throw SourceParseDiagnostic(message: "Give the helper one formal operator name with @TLAName(\"Name\").",
                source: attribute)
        }
        return name
    }
}

/// A named operator reads state roots directly. Atomic scheduling substitutes
/// pending writes in explicit arguments, so a call must precede writes to every
/// root its operator can read through that route.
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

    func reorderedRead(in statements: [AlgorithmStatementModel]) -> Conflict? {
        guard !byName.isEmpty else { return nil }
        var paths = [(statements, Set<String>())]
        while let (statements, previousWrites) = paths.popLast() {
            var writes = previousWrites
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
                if !writes.isEmpty {
                    for expression in expressions {
                        for name in expression.referencedOperatorNames.sorted() {
                            if let field = byName[name]?.intersection(writes).min() { return (name, field) }
                        }
                    }
                }
                writes.formUnion(targets)
                guard !branches.isEmpty else { continue }
                let suffix = statements.dropFirst(index + 1)
                paths += branches.reversed().map { ($0 + suffix, writes) }
                break
            }
        }
        return nil
    }
}
