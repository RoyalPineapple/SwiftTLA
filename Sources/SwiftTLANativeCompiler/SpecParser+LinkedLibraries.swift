import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// Resolve a qualified library call only when the plugin links its declaration and its namespace is in scope.
    func linkedLibraryFunction(
        _ call: FunctionCallExprSyntax, scope: TypedFacadeScope
    ) -> (String, FunctionDeclSyntax)? {
        guard let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = callee.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        let libraryName = receiver.baseName.sourceIdentifierName
        guard !scope.containsBinding(named: libraryName), !sourceScope.containsBinding(named: libraryName),
              sourceTypes.aliases[libraryName] == nil, sourceTypes.structs[libraryName] == nil,
              !sourceTypes.enums.contains(where: { $0.typeName == libraryName }),
              let library = linkedLibraries[libraryName] else { return nil }
        let name = callee.declName.baseName.sourceIdentifierName
        let functions = ModelHelperFunctions.staticFunctions(in: library.memberBlock.members).filter {
            $0.name.sourceIdentifierName == name
                && !$0.modifiers.contains { ["private", "fileprivate"].contains($0.name.text) }
        }
        guard functions.count == 1 else { return nil }
        return (libraryName, functions[0])
    }

    /// Build the same imported module an explicitly named instance would use, but only for the definitions
    /// actually reached through typed calls. The existing resolver and native emitter compile their bodies.
    func linkedLibraryInstances() throws(SourceParseDiagnostic) -> [FormalModuleInstance] {
        var instances: [FormalModuleInstance] = []
        for (libraryName, calls) in reachedLibraryFunctions.sorted(by: { $0.key < $1.key }) {
            let library = linkedLibraries[libraryName]!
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
