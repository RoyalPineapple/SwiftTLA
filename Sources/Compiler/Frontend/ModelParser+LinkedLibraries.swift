import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    func resolveLinkedLibrary(named name: String) -> LinkedLibrary? {
        guard case .source(let source, let formalModule) = linkedLibraries[name] else { return linkedLibraries[name] }
        if let library = linked.declarations[name]?.as(EnumDeclSyntax.self) {
            let entry = LinkedLibrary.declaration(library, formalModule: formalModule)
            linkedLibraries[name] = entry
            return entry
        }
        let resolved: LinkedLibrary
        do {
            let file = try AuthoredSwiftSource.parse(source)
            guard file.statements.count == 1, let library = file.statements.first?.item.as(EnumDeclSyntax.self) else {
                throw AuthoredSwiftSource.Error.malformed
            }
            resolved = .declaration(library, formalModule: formalModule)
        } catch {
            resolved = .invalid(String(describing: error))
        }
        linkedLibraries[name] = resolved
        return resolved
    }

    private func linkedLibraryReceiver(
        _ call: FunctionCallExprSyntax, scope: TypedFacadeScope
    ) -> (name: String, entry: LinkedLibrary, function: String)? {
        guard let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = callee.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = receiver.baseName.sourceIdentifierName
        guard !scope.containsBinding(named: name), !sourceScope.containsBinding(named: name),
              sourceTypes.aliases[name] == nil, sourceTypes.structs[name] == nil,
              !sourceTypes.enums.contains(where: { $0.typeName == name }),
              let entry = resolveLinkedLibrary(named: name) else { return nil }
        return (name, entry, callee.declName.baseName.sourceIdentifierName)
    }

    func recordLinkedLibraryIssue(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> Bool {
        guard let receiver = linkedLibraryReceiver(call, scope: scope) else { return false }
        let diagnostic: SourceParseDiagnostic
        switch receiver.entry {
        case .ambiguous(let names):
            diagnostic = SourceParseDiagnostic(
                message: "Ambiguous linked Swift library '\(receiver.name)'.", source: call,
                expected: "one linked library named '\(receiver.name)'", actual: names.joined(separator: ", "),
                nextSafeAction: "Link only the intended library or give the libraries distinct Swift names."
            )
        case .invalid(let message):
            diagnostic = SourceParseDiagnostic(
                message: "Invalid linked Swift library '\(receiver.name)'. \(message)", source: call)
        default:
            return false
        }
        linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? diagnostic
        return true
    }

    /// Resolve a qualified library call only when the target supplies its declaration and its namespace is in scope.
    func linkedLibraryFunction(
        _ call: FunctionCallExprSyntax, scope: TypedFacadeScope
    ) -> (String, FunctionDeclSyntax)? {
        guard let receiver = linkedLibraryReceiver(call, scope: scope),
              case .declaration(let library, formalModule: nil) = receiver.entry else { return nil }
        let functions = exportedLibraryFunctions(in: library).filter { $0.name.sourceIdentifierName == receiver.function }
        guard functions.count == 1 else { return nil }
        return (receiver.name, functions[0])
    }

    private func exportedLibraryFunctions(in library: EnumDeclSyntax) -> [FunctionDeclSyntax] {
        HelperFunctionSyntax.staticFunctions(in: library.memberBlock.members).filter {
            !$0.modifiers.contains { ["private", "fileprivate"].contains($0.name.text) }
        }
    }

    /// The implicit instance of an ordinary linked library contains its reached helper definitions.
    func linkedLibraryInstances() throws(SourceParseDiagnostic) -> [FormalModuleInstance] {
        var instances: [FormalModuleInstance] = []
        for (libraryName, calls) in reachedLibraryFunctions.sorted(by: { $0.key < $1.key }) {
            guard case .declaration(let library, formalModule: nil) = linkedLibraries[libraryName] else { continue }
            let names = calls.keys.sorted()
            do {
                let base = TLASpec(name: libraryName, variables: [], actions: [], invariants: [])
                let module = try composeLibrary(named: libraryName, syntax: library, base: base, startingAt: names)
                instances.append(FormalModuleInstance(libraryName, of: module))
            } catch {
                throw SourceParseDiagnostic(message: "Library '\(libraryName)': \(error)", source: calls[names[0]]!)
            }
        }
        return instances
    }

    private func composeLibrary(
        named name: String, syntax: EnumDeclSyntax, base: TLASpec, startingAt names: [String]
    ) throws -> TLASpec {
        let functions = try ModelHelperFunctions.read(in: syntax.memberBlock.members, startingAt: names)
        // Resolve record fields in the library’s own scope. The model calling
        // this library can have a local declaration with the same Swift name.
        var reached = syntax
        reached.memberBlock.members = MemberBlockItemListSyntax(functions.helpers.map { MemberBlockItemSyntax(decl: $0.declaration) })
        let shared = try linked.sharedDeclarations(namedIn: reached, typeParameters: [], actionNamespace: nil)
        let source = try SourceDeclarationTypes.metadata(in: syntax.memberBlock.members, linked: shared)
        var remaining = linkedLibraries
        remaining.removeValue(forKey: name)
        let parser = ParserSession(sourceTypes: source, linked: linked, linkedLibraries: remaining)
        var module = base
        module.formalOperatorDefinitions += try parser.helperDefinitions(functions)
        module.moduleInstances += try parser.linkedLibraryInstances()
        return module
    }
}
