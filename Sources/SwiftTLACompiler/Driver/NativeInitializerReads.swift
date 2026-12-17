import SwiftSyntax
import SwiftTLA

/// A direct initializer copy must read the local for the resolved source field.
enum NativeInitializerReads {
    static func validate(_ members: [DeclSyntax], for compilation: MacroCompilation) throws {
        let program = compilation.program
        let copies: [(target: VariableID, source: VariableID)] = program.behavior.initializations.compactMap { entry in
            guard case .value(let value) = entry.initialization, case .stateVariable(let source) = value.operation,
                  value.children.isEmpty else { return nil }
            return (entry.variable, source)
        }
        guard !copies.isEmpty else { return }

        let initializers = members.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == "_initialStates" }
        guard initializers.count == 1, let initializer = initializers.first, let body = initializer.body else {
            throw SourceParseDiagnostic(message: "Expected the generated initial-state body for direct field copies.",
                source: compilation.typeName)
        }

        let slots = nativeVariableSlots(program.layout)
        let bindings = InitializerBindingSites(names: Set(copies.compactMap { slots[$0.target] }))
        bindings.walk(body)
        for copy in copies {
            guard let target = slots[copy.target], let source = slots[copy.source] else {
                throw SourceParseDiagnostic(message: "A resolved initializer copy is missing its generated field slot.", source: initializer)
            }
            let declarations = bindings.matches[target, default: []]
            guard declarations.count == 1, let declaration = declarations.first, declaration.bindingSpecifier.text == "let",
                  declaration.bindings.count == 1, let binding = declaration.bindings.first, binding.typeAnnotation != nil,
                  let operand = binding.initializer?.value, FieldIdentityProjection.directName(operand, source) else {
                throw SourceParseDiagnostic(message: "Generated initializer '\(target)' must read resolved field '\(source)'.",
                    source: declarations.first.map { Syntax($0) } ?? Syntax(initializer))
            }
        }
    }
}

private final class InitializerBindingSites: SyntaxVisitor {
    private let names: Set<String>
    private(set) var matches: [String: [VariableDeclSyntax]] = [:]

    init(names: Set<String>) {
        self.names = names
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text, names.contains(name) {
                matches[name, default: []].append(node)
            }
        }
        return .skipChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Initial candidate loops call local branch functions. The branch visitor is the only generated
        // call whose closure directly contains initializer declarations.
        FieldIdentityProjection.libraryCall(node, named: "_visitNativeInitialBranch") ? .visitChildren : .skipChildren
    }
}
