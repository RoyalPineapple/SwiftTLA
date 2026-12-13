import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    private func resolveLinkedLibrary(named name: String) -> LinkedLibrary? {
        guard case .source(let source, let formalModule) = linkedLibraries[name] else { return linkedLibraries[name] }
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

    /// Resolve a qualified library call only when the plugin links its declaration and its namespace is in scope.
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

    /// Keep a declared formal module and add its authored operators before the explicit instance is created.
    func explicitFormalLibrary(named name: String, source: ExprSyntax) -> TLASpec? {
        guard let entry = resolveLinkedLibrary(named: name) else { return nil }
        switch entry {
        case .ambiguous(let names):
            linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? SourceParseDiagnostic(
                message: "Ambiguous linked Swift library '\(name)'.", source: source,
                expected: "one linked library named '\(name)'", actual: names.joined(separator: ", "),
                nextSafeAction: "Link only the intended library or give the libraries distinct Swift names."
            )
            return nil
        case .invalid(let message):
            linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? SourceParseDiagnostic(
                message: "Invalid linked Swift library '\(name)'. \(message)", source: source)
            return nil
        case .source, .declaration(_, formalModule: nil):
            return nil
        case .declaration(let syntax, formalModule: .some(let base)):
            guard importedModules[name] == nil else {
                linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? SourceParseDiagnostic(
                    message: "Ambiguous linked formal module '\(name)'.", source: source)
                return nil
            }
            do {
                let names = exportedLibraryFunctions(in: syntax).map { $0.name.sourceIdentifierName }
                var module = try composeLibrary(named: name, syntax: syntax, base: base, startingAt: names)
                module.requiresCompleteInstanceBindings = true
                return module
            } catch {
                linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? SourceParseDiagnostic(
                    message: "Library '\(name)': \(error)", source: source)
                return nil
            }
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
        let source = try SourceDeclarationTypes.metadata(in: syntax.memberBlock.members)
        var remaining = linkedLibraries
        remaining.removeValue(forKey: name)
        let parser = ParserSession(sourceTypes: source, importedModules: importedModules, linkedLibraries: remaining)
        var module = base
        module.formalOperatorDefinitions += try parser.helperDefinitions(functions)
        module.moduleInstances += try parser.linkedLibraryInstances()
        return module
    }
}
