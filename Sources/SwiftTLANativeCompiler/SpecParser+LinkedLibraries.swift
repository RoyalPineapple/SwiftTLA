import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    private func linkedLibraryReceiver(
        _ call: FunctionCallExprSyntax, scope: TypedFacadeScope
    ) -> (name: String, entry: LinkedLibrary, function: String)? {
        guard let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = callee.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = receiver.baseName.sourceIdentifierName
        guard !scope.containsBinding(named: name), !sourceScope.containsBinding(named: name),
              sourceTypes.aliases[name] == nil, sourceTypes.structs[name] == nil,
              !sourceTypes.enums.contains(where: { $0.typeName == name }),
              let entry = linkedLibraries[name] else { return nil }
        return (name, entry, callee.declName.baseName.sourceIdentifierName)
    }

    func recordLinkedLibraryAmbiguity(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> Bool {
        guard let receiver = linkedLibraryReceiver(call, scope: scope),
              case .ambiguous(let names) = receiver.entry else { return false }
        if linkedLibraryDiagnostic == nil {
            linkedLibraryDiagnostic = SourceParseDiagnostic(
                message: "Ambiguous linked Swift library '\(receiver.name)'.", source: call,
                expected: "one linked library named '\(receiver.name)'", actual: names.joined(separator: ", "),
                nextSafeAction: "Link only the intended library or give the libraries distinct Swift names."
            )
        }
        return true
    }

    /// Resolve a qualified library call only when the plugin links its declaration and its namespace is in scope.
    func linkedLibraryFunction(
        _ call: FunctionCallExprSyntax, scope: TypedFacadeScope
    ) -> (String, FunctionDeclSyntax)? {
        guard let receiver = linkedLibraryReceiver(call, scope: scope),
              case .declaration(let library) = receiver.entry else { return nil }
        let functions = HelperFunctionSyntax.staticFunctions(in: library.memberBlock.members).filter {
            $0.name.sourceIdentifierName == receiver.function
                && !$0.modifiers.contains { ["private", "fileprivate"].contains($0.name.text) }
        }
        guard functions.count == 1 else { return nil }
        return (receiver.name, functions[0])
    }

    /// Build the same imported module an explicitly named instance would use, but only for the definitions
    /// actually reached through typed calls. The existing resolver and native emitter compile their bodies.
    func linkedLibraryInstances() throws(SourceParseDiagnostic) -> [FormalModuleInstance] {
        var instances: [FormalModuleInstance] = []
        for (libraryName, calls) in reachedLibraryFunctions.sorted(by: { $0.key < $1.key }) {
            guard case .declaration(let library) = linkedLibraries[libraryName] else { continue }
            let names = calls.keys.sorted()
            do {
                let functions = try ModelHelperFunctions.read(
                    in: library.memberBlock.members, startingAt: names)
                let source = try SourceDeclarationTypes.metadata(in: library.memberBlock.members)
                var remaining = linkedLibraries
                remaining.removeValue(forKey: libraryName)
                let parser = ParserSession(sourceTypes: source, importedModules: importedModules, linkedLibraries: remaining)
                let definitions = try parser.helperDefinitions(functions)
                var module = TLASpec(name: libraryName, variables: [], actions: [], invariants: [])
                module.formalOperatorDefinitions = definitions
                module.moduleInstances = try parser.linkedLibraryInstances()
                instances.append(FormalModuleInstance(libraryName, of: module))
            } catch {
                throw SourceParseDiagnostic(message: "Library '\(libraryName)': \(error)", source: calls[names[0]]!)
            }
        }
        return instances
    }
}
