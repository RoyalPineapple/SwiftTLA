import SwiftOperators
import enum SwiftTLAStandardLibraries.TLAStandardLibrary
import SwiftSyntax

/// Only a marked enum supplies shared functions. Follow calls so that an unused
/// library member can use Swift outside the model subset.
struct LibraryReader {
    struct Method {
        let owner: String
        let function: FunctionDeclSyntax
        var name: String { "\(owner).\(function.name.text)" }
    }

    /// Fold the source retained by each standard @TLALibrary once, just as for
    /// libraries supplied as Swift files. Read only methods reachable from this model.
    static let standard: [EnumDeclSyntax] = TLAStandardLibrary.authoredLibraries.compactMap { source in
        let parsed = Gate.parse(source)
        let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
        return tree.statements.first?.item.as(EnumDeclSyntax.self)
    }

    private var methods: [String: [Method]] = [:]

    init(_ declarations: [EnumDeclSyntax]) {
        let visible = Set(declarations.map { $0.name.text })
        for declaration in declarations { collect(declaration, prefix: "") }
        for library in Self.standard where !visible.contains(library.name.text) { collect(library, prefix: "") }
    }

    private mutating func collect(_ declaration: EnumDeclSyntax, prefix: String) {
        let owner = prefix + declaration.name.text
        for member in declaration.memberBlock.members {
            if let nested = member.decl.as(EnumDeclSyntax.self) { collect(nested, prefix: owner + ".") }
            guard declaration.attributes.has(Vocabulary.library), let function = member.decl.as(FunctionDeclSyntax.self) else { continue }
            let method = Method(owner: owner, function: function)
            methods[method.name, default: []].append(method)
        }
    }

    func used(by declaration: StructDeclSyntax, holder: Bool, targetBody: inout Bool) -> [Method] {
        let calls = Calls(viewMode: .sourceAccurate)
        calls.walk(declaration)
        if holder {
            // A missing receiver stops the lexical read before it checks the
            // arguments and output handlers. Choose their owner from the same
            // direct calls in both reads, before following any library bodies.
            var local = Gate.heldTypes(declaration)
            local.formUnion(ClosedWorld.standardTypes)
            local.formUnion(ClosedWorld.freeWords)
            local.formUnion(Self.standard.map(\.name.text))
            local.formUnion([declaration.name.text, "Self", "self", "outputs", "position", "MemberID",
                             "Swift", "SwiftTLA", "FormalSet", "FormalDictionary"])
            for item in declaration.memberBlock.members {
                if let field = Gate.StoredProperty(item) { local.insert(field.identifier.text) }
                if let named = item.decl.asProtocol(NamedDeclSyntax.self) { local.insert(named.name.text) }
            }
            targetBody = calls.roots.contains { name in
                let base = name.hasPrefix("$") ? String(name.dropFirst()) : name
                return !local.contains(base) && TupleType(rawValue: base) == nil
            }
        }
        var used: [Method] = []
        var visited: Set<String> = []
        var index = 0
        while index < calls.names.count {
            let name = calls.names[index]
            index += 1
            guard visited.insert(name).inserted, let matches = methods[name] else { continue }
            for method in matches {
                used.append(method)
                calls.owner = method.owner
                if let body = method.function.body { calls.walk(body) }
            }
        }
        return used
    }

    static func name(_ call: FunctionCallExprSyntax, owner: String?) -> String? {
        let callee = call.calledExpression
        if let function = callee.as(DeclReferenceExprSyntax.self) {
            return owner.map { "\($0).\(function.baseName.text)" }
        }
        guard let access = callee.as(MemberAccessExprSyntax.self), let base = access.base else { return nil }
        if let reference = base.as(DeclReferenceExprSyntax.self), ["Self", "self"].contains(reference.baseName.text) {
            return owner.map { "\($0).\(access.declName.baseName.text)" }
        }
        var path = [access.declName.baseName.text]
        var receiver = base
        while let member = receiver.as(MemberAccessExprSyntax.self), let prefix = member.base {
            path.append(member.declName.baseName.text)
            receiver = prefix
        }
        guard let root = receiver.as(DeclReferenceExprSyntax.self), !isBound(root) else { return nil }
        path.append(root.baseName.text)
        return path.reversed().joined(separator: ".")
    }

    /// Only a type can qualify a library call. Resolve shadowing at the use,
    /// including when another statement really calls this library method.
    private static func isBound(_ root: DeclReferenceExprSyntax) -> Bool {
        let name = root.baseName.text
        var context = root.parent
        while let scope = context {
            if let items = scope.as(CodeBlockItemListSyntax.self) {
                for item in items.prefix(while: { $0.endPosition <= root.position }) {
                    if let variable = item.item.as(VariableDeclSyntax.self), variable.bindings.contains(where: {
                        $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name
                    }) { return true }
                }
            }
            if let closure = scope.as(ClosureExprSyntax.self), case .simpleInput(let parameters) = closure.signature?.parameterClause,
               parameters.contains(where: { $0.name.text == name }) { return true }
            let signature = scope.as(FunctionDeclSyntax.self)?.signature ?? scope.as(InitializerDeclSyntax.self)?.signature
            if signature?.parameterClause.parameters.contains(where: { ($0.secondName ?? $0.firstName).text == name }) == true {
                return true
            }
            if scope.is(StructDeclSyntax.self) || scope.is(EnumDeclSyntax.self) { break }
            context = scope.parent
        }
        return false
    }

    private final class Calls: SyntaxVisitor {
        var owner: String?
        var names: [String] = []
        var roots = Set<String>()

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = LibraryReader.name(node, owner: owner) {
                names.append(name)
                if owner == nil, let root = name.split(separator: ".").first { roots.insert(String(root)) }
            } else if owner == nil, let callee = node.calledExpression.as(DeclReferenceExprSyntax.self),
                      !LibraryReader.isBound(callee) {
                roots.insert(callee.baseName.text)
            }
            return .visitChildren
        }
    }
}
