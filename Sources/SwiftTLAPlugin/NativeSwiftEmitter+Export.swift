import Foundation
import SwiftSyntax
import SwiftTLA

extension NativeSwiftEmitter {
    mutating func exportDeclarations() throws -> [DeclSyntax] {
        let parameters = program.layout.parameters.isEmpty ? "" : "configuration: Configuration"
        let body: String
        do {
            let module = try renderedExport ?? program.renderModule()
            let plusCal: String
            do {
                plusCal = try program.renderAuthoredPlusCal(declarations: module).map {
                    ".success(\(String(reflecting: $0)))"
                } ?? "nil"
            } catch let diagnostic as CompilationDiagnostic {
                plusCal = ".failure(\(exportDiagnostic(diagnostic)))"
            }
            var plusCalProfiles: [String] = []
            for profile in program.behavior.fairnessProfiles {
                do {
                    if let source = try program.renderAuthoredPlusCal(
                        declarations: module, fairnessProfile: profile) {
                        plusCalProfiles.append("\(String(reflecting: profile.name)): .success(\(String(reflecting: source)))")
                    }
                } catch let diagnostic as CompilationDiagnostic {
                    plusCalProfiles.append("\(String(reflecting: profile.name)): .failure(\(exportDiagnostic(diagnostic)))")
                }
            }
            let parameterBindings = try program.layout.parameters.map { parameter in
                guard let type = program.bindingTypes[parameter.binder],
                      let name = program.binderNames[parameter.binder] else {
                    throw unsupported("unresolved export parameter: \(parameter.reference.name)")
                }
                let value = try formalValue("configuration.`\(parameter.reference.name)`", type: type)
                return "(name: \(String(reflecting: name)), value: \(value))"
            }
            let declarations = module.configuration.declarations.map { String(reflecting: $0) }
            let imports = try module.imports.map { imported in
                guard let owner = module.importedOwnership.first(where: { $0.moduleName == imported.name }) else {
                    throw unsupported("missing imported module ownership: \(imported.name)")
                }
                return "(name: \(String(reflecting: imported.name)), source: \(String(reflecting: imported.tla)), structuralPath: \(String(reflecting: owner.structuralPath)))"
            }.joined(separator: ",\n")
            let dependencies = module.dependencies.map {
                "(importingModule: \(String(reflecting: $0.importingModule)), importedModule: \(String(reflecting: $0.importedModule)), structuralPath: \(String(reflecting: $0.structuralPath)))"
            }.joined(separator: ",\n")
            let actions = module.renderedActions.map { action in
                "RenderedAction(sourceName: \(String(reflecting: action.sourceName)), emittedBaseName: \(String(reflecting: action.emittedBaseName)), arguments: [\(action.arguments.map(renderedLiteral).joined(separator: ", "))], renderedName: \(String(reflecting: action.renderedName)))"
            }
            var actionMetadata = "\(module.symbolicActions.isEmpty ? "let" : "var") _actions: [RenderedAction] = [\(actions.joined(separator: ", "))]"
            for id in module.symbolicActions {
                let action = program[id]
                var loops: [String] = []
                var arguments: [String] = []
                for binding in action.bindings {
                    try program.requireImmutableDomain(binding.domain,
                        path: "export.actions.\(program.layout.actions[id.ordinal].renderedName).\(binding.sourceName).domain")
                    loops.append("for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {")
                    arguments.append(try formalValue(binder(binding.binder), type: program.bindingTypes[binding.binder]!))
                }
                let name = String(reflecting: program.layout.actions[id.ordinal].renderedName)
                actionMetadata += "\n" + loops.joined(separator: "\n") + "\n" + """
                let _arguments: [SwiftTLA.TLAValue] = [\(arguments.joined(separator: ", "))]
                _actions.append(RenderedAction(sourceName: \(name), arguments: _arguments,
                    renderedName: FormalActionCall(name: \(name), arguments: _arguments).description))
                """ + String(repeating: "\n}", count: loops.count)
            }
            var obligationMetadata = "var _obligations: [\(nativeStringType): [_RenderedTemporalObligation]] = [:]"
            for property in program.behavior.temporalProperties {
                guard let obligations = module.temporalObligations[property.id] else { continue }
                var loops: [String] = []
                var substitutions: [String] = []
                for binding in property.bindings {
                    try program.requireImmutableDomain(binding.domain, path: "export.properties.\(property.name).domain")
                    guard let name = module.temporalBindingNames[binding.binder],
                          let type = program.bindingTypes[binding.binder] else {
                        throw unsupported("unresolved temporal export binding: \(binding.sourceName)")
                    }
                    loops.append("for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {")
                    let value = try formalValue(binder(binding.binder), type: type)
                    substitutions.append("\(String(reflecting: "LET " + name + " == ")) + (\(value)).description + \(String(reflecting: " IN "))")
                }
                let prefix = substitutions.isEmpty ? "\"\"" : substitutions.joined(separator: " + ")
                obligationMetadata += "\n" + loops.joined(separator: "\n")
                for obligation in obligations {
                    obligationMetadata += """

                    _obligations[\(String(reflecting: property.name)), default: []].append(
                        _RenderedTemporalObligation(initialCondition: \(prefix) + \(String(reflecting: obligation.initialCondition)),
                            property: \(prefix) + \(String(reflecting: obligation.property))))
                    """
                }
                obligationMetadata += String(repeating: "\n}", count: loops.count)
            }
            if module.temporalObligations.isEmpty {
                obligationMetadata = "let _obligations: [\(nativeStringType): [_RenderedTemporalObligation]] = [:]"
            }
            let generatedLinks = try program.generatedRefinements.map { refinement in
                let target = refinement.targetModelType
                let configuration = try generatedRefinementParameters(refinement)
                func renderedBindings(_ bindings: [CompiledGeneratedModelBinding]) throws -> String {
                    try bindings.map { binding in
                        let value = try program.renderGeneratedModelValue(binding.value)
                        return "(\\.\(binding.fieldName), \(String(reflecting: value)))"
                    }.joined(separator: ", ")
                }
                return """
                _rendered = try _rendered.addingGeneratedRefinement(
                    \(String(reflecting: refinement.name)),
                    instance: \(String(reflecting: refinement.instanceName)), of: \(target).self,
                    configuration: \(configuration.isEmpty ? "" : "try ")\(target).Configuration(\(configuration)),
                    behavior: .\(refinement.behavior.rawValue),
                    parameters: [\(try renderedBindings(refinement.parameters))],
                    state: [\(try renderedBindings(refinement.state))])
                """
            }
            let failures = module.actionFailureOperators.sorted { $0.key < $1.key }.map {
                "\(String(reflecting: $0.key)): \(String(reflecting: $0.value))"
            }
            let failureOperators = "[" + (failures.isEmpty ? ":" : failures.joined(separator: ", ")) + "]"
            let ordered = module.orderedActionFailures.sorted { $0.key < $1.key }.map { name, sites in
                let rows = sites.map { site in
                    let predicate = String(reflecting: site.predicate)
                    let operation = site.operation.map { String(reflecting: $0) } ?? "nil"
                    let operands = site.operands.map { String(reflecting: $0) } ?? "nil"
                    return "(" + [predicate, operation, operands].joined(separator: ", ") + ")"
                }
                return String(reflecting: name) + ": [" + rows.joined(separator: ", ") + "]"
            }
            let orderedFailureArgument = model.hasPublicActionDeclarations && !ordered.isEmpty
                ? "_generatedOrderedActionFailures: [" + ordered.joined(separator: ", ") + "],"
                : ""
            body = """
            \(actionMetadata)
            \(obligationMetadata)
            \(generatedLinks.isEmpty ? "let" : "var") _rendered = try RenderedSpecification(_generatedModule: \(String(reflecting: module.moduleName)),
                source: \(String(reflecting: module.renderedModuleSource)),
                compilationIdentity: \(String(reflecting: program.identity.value)),
                declarations: [\(declarations.joined(separator: ", "))],
                _generatedConstants: [\(module.constantValues.map { "ConstantDecl(\(String(reflecting: $0.name)), \(renderedLiteral($0.value)))" }.joined(separator: ", "))],
                checkDeadlock: \(module.configuration.checkDeadlock),
                _generatedIntegerBitWidth: \(Int.bitWidth),
                _generatedIntrinsicInvariants: \(String(reflecting: module.configuration.intrinsicInvariants)),
                invariants: \(String(reflecting: module.configuration.invariants)),
                reachabilityProperties: \(String(reflecting: module.configuration.reachabilityProperties)),
                properties: \(String(reflecting: module.configuration.properties)),
                refinements: \(String(reflecting: module.configuration.refinements)),
                symmetry: \(String(reflecting: module.configuration.symmetry)),
                viewOperators: \(String(reflecting: module.configuration.viewOperators)),
                postconditionOperators: \(String(reflecting: module.configuration.postconditionOperators)),
                actions: _actions, _generatedPlusCal: \(plusCal),
                _generatedPlusCalProfiles: \(plusCalProfiles.isEmpty ? "[:]" : "[" + plusCalProfiles.joined(separator: ", ") + "]"),
                _assumptionsOnly: \(module.configuration.assumptionsOnly),
                _behaviorSpecificationName: \(String(reflecting: module.configuration.specificationName)),
                _generatedParameters: [\(parameterBindings.joined(separator: ", "))],
                _generatedImports: [\(imports)], _generatedDependencies: [\(dependencies)],
                _generatedFairnessProfileOperators: \(program.behavior.fairnessProfiles.isEmpty ? "[:]" : "[" + program.behavior.fairnessProfiles.map {
                    "\(String(reflecting: $0.name)): \(String(reflecting: $0.operatorName))"
                }.joined(separator: ", ") + "]"),
                _generatedInitialEvaluationFailure: \(module.initialEvaluationFailure.map { String(reflecting: $0) } ?? "nil"),
                _generatedInitialEvaluationFailureRecord: \(module.initialEvaluationFailureRecord.map { String(reflecting: $0) } ?? "nil"),
                \(model.hasPublicActionDeclarations ? "_generatedActionFailureOperators: \(failureOperators)," : "")\(orderedFailureArgument.isEmpty ? "" : "\n    " + orderedFailureArgument)
                _generatedTemporalObligations: _obligations)
            \(generatedLinks.joined(separator: "\n"))
            return _rendered
            """
        } catch let diagnostic as CompilationDiagnostic {
            body = """
            throw \(exportDiagnostic(diagnostic))
            """
        }
        var declarations = try nativeDeclarations("""
        public static func render(\(parameters)) throws -> RenderedSpecification {
            \(body)
        }
        """)
        if let stackSeed = model.stackSeedSource {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(stackSeed).base64EncodedString()
            let receipt = Trivia(pieces: [.lineComment("// SwiftTLA.OrderedIntStackSeedSource.v1 " + encoded), .newlines(1)])
            declarations[0].leadingTrivia = receipt + declarations[0].leadingTrivia
        }
        try verifyGeneratedExportDefaultDeadlock(declarations.first,
            required: program.requiresSourceDefaultDeadlockOutput)
        return declarations
    }

    private func exportDiagnostic(_ diagnostic: CompilationDiagnostic) -> String {
        """
        CompilationDiagnostic(code: .\(diagnostic.code), stage: .\(diagnostic.stage),
            path: \(String(reflecting: diagnostic.path)), expected: \(String(reflecting: diagnostic.expected)),
            actual: \(String(reflecting: diagnostic.actual)), nextSafeAction: \(String(reflecting: diagnostic.nextSafeAction)))
        """
    }
}

func verifyGeneratedExportDefaultDeadlock(_ declaration: DeclSyntax?, required: Bool) throws {
    guard required else { return }
    let function = declaration?.as(FunctionDeclSyntax.self)
    let calls = function?.body?.statements.compactMap { statement -> FunctionCallExprSyntax? in
        guard let binding = statement.item.as(VariableDeclSyntax.self)?.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_rendered",
              let attempt = binding.initializer?.value.as(TryExprSyntax.self) else { return nil }
        return attempt.expression.as(FunctionCallExprSyntax.self)
    } ?? []
    let selections = calls.first?.arguments.filter { $0.label?.text == "checkDeadlock" } ?? []
    let returned = function?.body?.statements.compactMap { $0.item.as(ReturnStmtSyntax.self) } ?? []
    guard function?.name.text == "render", calls.count == 1,
          calls[0].calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "RenderedSpecification",
          selections.count == 1,
          selections[0].expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true",
          returned.count == 1,
          function?.body?.statements.last?.item.as(ReturnStmtSyntax.self)?
            .expression?.as(DeclReferenceExprSyntax.self)?.baseName.text == "_rendered" else {
        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.export.defaultDeadlock",
            expected: "one authored #spec default checkDeadlock: true argument returned by the generated TLA export",
            actual: "the generated TLA export changes or omits the default deadlock check",
            nextSafeAction: "Report this generated TLA export failure.")
    }
}
