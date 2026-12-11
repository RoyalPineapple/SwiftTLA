import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

package func inlineValidationName(in call: FunctionCallExprSyntax) -> String? {
    guard let first = call.arguments.first, first.label == nil,
          let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty,
          call.trailingClosure != nil || call.arguments.contains(where: { $0.label?.text == "configuration" }) else { return nil }
    let remaining = call.arguments.dropFirst().filter { $0.label?.text != "configuration" }
    guard remaining.isEmpty || (remaining.count == 1 && remaining.first?.label?.text == "label"
        && remaining.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty == false)
    else { return nil }
    return name
}

extension ParserSession {
    func validationRoot(_ call: FunctionCallExprSyntax) -> FunctionCallExprSyntax? {
        var root = call
        while let member = root.calledExpression.as(MemberAccessExprSyntax.self),
              ["expect", "expectDeadlock", "checking", "checkingDeadlock", "checkingMode", "simulating", "behavior", "usingSymmetry", "usingFairness", "viewing", "postcondition"].contains(member.declName.baseName.sourceIdentifierName),
              let base = member.base?.as(FunctionCallExprSyntax.self) {
            root = base
        }
        return compilerGrammarName(in: root.calledExpression) == "Validation" ? root : nil
    }

    func parseValidation(_ call: FunctionCallExprSyntax, into components: inout TLASpec,
                         boundName: String? = nil) -> Bool {
        var root = call
        var overrides: [FunctionCallExprSyntax] = []
        while let member = root.calledExpression.as(MemberAccessExprSyntax.self),
              ["expect", "expectDeadlock", "checking", "checkingDeadlock", "checkingMode", "simulating", "behavior", "usingSymmetry", "usingFairness", "viewing", "postcondition"].contains(member.declName.baseName.sourceIdentifierName),
              let base = member.base?.as(FunctionCallExprSyntax.self) {
            overrides.append(root)
            root = base
        }
        guard compilerGrammarName(in: root.calledExpression) == "Validation" else { return false }
        func declaration() throws(SourceParseDiagnostic) -> ValidationDeclaration {
            guard let name = boundName ?? inlineValidationName(in: root),
                  boundName == nil || root.arguments.allSatisfy({ $0.label?.text == "label" }),
                  root.trailingClosure != nil || !configurationFields.isEmpty else {
                throw SourceParseDiagnostic(message: "Validation requires a nonempty inline name literal or an immutable let binding, followed by typed parameter bindings.", source: root)
            }
            if boundName == nil, let argument = root.arguments.first {
                declarationLocations.properties["validation.\(name)", default: []].append(
                    argument.expression.positionAfterSkippingLeadingTrivia.utf8Offset)
            }
            let displayLabel = try declarationDisplayLabel(root, kind: "validation")
            var bindings: [ValidationBinding] = []
            if let argument = root.arguments.first(where: { $0.label?.text == "configuration" }) {
                guard root.arguments.filter({ $0.label?.text == "configuration" }).count == 1, root.trailingClosure == nil,
                      !configurationFields.isEmpty, let initCall = argument.expression.as(FunctionCallExprSyntax.self),
                      initCall.trailingClosure == nil, initCall.additionalTrailingClosures.isEmpty,
                      [".init", "Configuration", "Configuration.init"].contains(initCall.calledExpression.trimmedDescription),
                      initCall.arguments.map({ $0.label?.text }) == configurationFields.map({ Optional($0.name) }) else {
                    throw SourceParseDiagnostic(message: "Supply this model's Configuration with all its labeled fields.", source: argument)
                }
                for value in initCall.arguments {
                    guard let key = value.label?.text, let parameter = configurationParameters[key],
                          let expression = decodeTypedFacadeValue(value.expression, scope: sourceScope, expectedType: parameter.type) else {
                        throw SourceParseDiagnostic(message: "Invalid configuration value.", source: value)
                    }
                    recordValidationBinding(named: name, parameter: key, at: value.expression)
                    bindings.append(.init(parameter: parameter.reference, value: expression))
                }
            } else if root.trailingClosure == nil {
                throw SourceParseDiagnostic(message: "Supply a configuration or validation bindings.", source: root)
            }
            for statement in root.trailingClosure?.statements ?? [] {
                guard case .expr(let expression) = statement.item,
                      let binding = expression.as(FunctionCallExprSyntax.self),
                      compilerGrammarName(in: binding.calledExpression) == "Bind",
                      binding.arguments.count == 2,
                      let first = binding.arguments.first, let last = binding.arguments.last,
                      last.label?.text == "to",
                      case .parameter(let parameter)? = decodeTypedFacadeValue(first.expression, scope: sourceScope),
                      let value = decodeTypedFacadeValue(last.expression, scope: sourceScope,
                        expectedType: typedFacadeValueType(first.expression, scope: sourceScope)) else {
                    throw SourceParseDiagnostic(message: "Validation bindings require Bind(modelParameter, to: value).", source: statement)
                }
                recordValidationBinding(named: name, parameter: parameter.name, at: last.expression)
                bindings.append(.init(parameter: parameter, value: value))
            }
            var scenario = ValidationDeclaration(name: name, displayLabel: displayLabel, bindings: bindings)
            for override in overrides.reversed() {
                if let member = override.calledExpression.as(MemberAccessExprSyntax.self) {
                    if member.declName.baseName.sourceIdentifierName == "postcondition" {
                        let arguments = Array(override.arguments)
                        guard (1...3).contains(arguments.count), arguments[0].label == nil,
                              let condition = decodeTypedFacadeValue(arguments[0].expression, scope: sourceScope) else {
                            throw SourceParseDiagnostic(message: "Postcondition requires a typed Boolean expression.", source: override)
                        }
                        var name: String?
                        var expected: ValidationExpectation = .satisfied
                        var hasExpectation = false
                        for argument in arguments.dropFirst() {
                            switch argument.label?.text {
                            case "name" where name == nil && !hasExpectation:
                                guard let literal = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                                    throw SourceParseDiagnostic(message: "Postcondition name must be a string literal.", source: argument)
                                }
                                name = literal
                            case "expecting" where !hasExpectation:
                                guard let selected = argument.expression.as(MemberAccessExprSyntax.self),
                                      let outcome = ValidationExpectation(rawValue: selected.declName.baseName.sourceIdentifierName) else {
                                    throw SourceParseDiagnostic(message: "Postcondition expectation must be .satisfied or .violated.", source: argument)
                                }
                                expected = outcome
                                hasExpectation = true
                            default:
                                throw SourceParseDiagnostic(message: "Invalid or duplicate postcondition modifier argument.", source: argument)
                            }
                        }
                        scenario.postconditionSelections.append((name, condition, expected))
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "viewing" {
                        guard override.arguments.count == 1,
                              let argument = override.arguments.first,
                              let value = decodeTypedFacadeValue(argument.expression, scope: sourceScope) else {
                            throw SourceParseDiagnostic(message: "View selection requires a typed state expression.", source: override)
                        }
                        scenario.viewSelections.append(value)
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "behavior" {
                        guard override.arguments.count == 1,
                              let value = override.arguments.first?.expression.as(MemberAccessExprSyntax.self),
                              let behavior = ModelBehavior(rawValue: value.declName.baseName.sourceIdentifierName) else {
                            throw SourceParseDiagnostic(message: "Behavior selection requires .specification or .initialAndNext.", source: override)
                        }
                        scenario.behaviorSelections.append(behavior)
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "usingSymmetry" {
                        guard override.arguments.count == 1,
                              let argument = override.arguments.first,
                              let reference = argument.expression.as(DeclReferenceExprSyntax.self),
                              let symmetry = specBindings.symmetries[reference.baseName.sourceIdentifierName] else {
                            throw SourceParseDiagnostic(message: "Symmetry selection requires a registered model-owned symmetry binding.", source: override)
                        }
                        recordValidationSymmetry(named: scenario.name, at: argument.expression)
                        scenario.symmetrySelections.append(symmetry.reference)
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "usingFairness" {
                        guard override.arguments.count == 1,
                              let argument = override.arguments.first,
                              let reference = argument.expression.as(DeclReferenceExprSyntax.self),
                              let profile = specBindings.fairnessProfiles[reference.baseName.sourceIdentifierName] else {
                            throw SourceParseDiagnostic(message: "Fairness selection requires a registered model-owned profile binding.", source: override)
                        }
                        recordValidationFairness(named: scenario.name, at: argument.expression)
                        scenario.fairnessProfileSelections.append(profile.reference)
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "checkingMode" {
                        guard override.arguments.count == 1,
                              let value = override.arguments.first?.expression.as(MemberAccessExprSyntax.self) else {
                            throw SourceParseDiagnostic(message: "Checking mode requires .exhaustive or .decisiveCounterexample.", source: override)
                        }
                        let mode: ValidationCheckingMode
                        switch value.declName.baseName.sourceIdentifierName {
                        case "exhaustive": mode = .exhaustive
                        case "decisiveCounterexample": mode = .decisiveCounterexample
                        default: throw SourceParseDiagnostic(message: "Checking mode requires .exhaustive or .decisiveCounterexample.", source: override)
                        }
                        scenario.checkingModeSelections.append(mode)
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "simulating" {
                        let arguments = Array(override.arguments)
                        guard (1...2).contains(arguments.count),
                              arguments[0].label?.text == "traces",
                              let traces = SourceIntegerLiteral.value(arguments[0].expression),
                              arguments.count == 1 || arguments[1].label?.text == "maximumDepth" else {
                            throw SourceParseDiagnostic(message: "Simulation requires simulating(traces: positiveInt, maximumDepth: positiveInt).", source: override)
                        }
                        let maximumDepth = arguments.count == 2
                            ? SourceIntegerLiteral.value(arguments[1].expression) : 100
                        guard let maximumDepth, traces > 0, maximumDepth > 0 else {
                            throw SourceParseDiagnostic(message: "Simulation trace count and maximum depth must be positive integer literals.", source: override)
                        }
                        scenario.checkingModeSelections.append(.simulation(
                            traces: traces, maximumDepth: maximumDepth))
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "checking" {
                        guard override.arguments.count == 1, let argument = override.arguments.first,
                              argument.label?.text == "only",
                              let array = argument.expression.as(ArrayExprSyntax.self) else {
                            throw SourceParseDiagnostic(message: "Check selection requires checking(only: [modelProperty]).", source: override)
                        }
                        var references: [PropertyReference] = []
                        for element in array.elements {
                            if let key = element.expression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
                               let action = specBindings.publicActions[key] {
                                scenario.publicActionSelections.append(action.reference)
                                continue
                            }
                            guard let reference = element.expression.as(DeclReferenceExprSyntax.self),
                                  let property = specBindings.properties[reference.baseName.sourceIdentifierName] else {
                                throw SourceParseDiagnostic(message: "Check selection requires model-owned property handles.", source: element)
                            }
                            references.append(property.reference)
                        }
                        scenario.propertySelections.append(references)
                        continue
                    }
                    if member.declName.baseName.sourceIdentifierName == "checkingDeadlock" {
                        guard override.arguments.count == 1,
                              let literal = override.arguments.first?.expression.as(BooleanLiteralExprSyntax.self) else {
                            throw SourceParseDiagnostic(message: "Deadlock selection requires checkingDeadlock(true) or checkingDeadlock(false).", source: override)
                        }
                        scenario.deadlockSelections.append(literal.literal.text == "true")
                        continue
                    }
                }
                guard let member = override.calledExpression.as(MemberAccessExprSyntax.self),
                      let last = override.arguments.last,
                      let outcome = last.expression.as(MemberAccessExprSyntax.self),
                      let expected = ValidationExpectation(rawValue: outcome.declName.baseName.sourceIdentifierName) else {
                    throw SourceParseDiagnostic(message: "An expectation requires .satisfied or .violated.", source: override)
                }
                if member.declName.baseName.sourceIdentifierName == "expectDeadlock", override.arguments.count == 1 {
                    scenario.deadlockExpectations.append(expected)
                } else if member.declName.baseName.sourceIdentifierName == "expect", override.arguments.count == 2,
                          let first = override.arguments.first?.expression.as(DeclReferenceExprSyntax.self),
                          let property = specBindings.properties[first.baseName.sourceIdentifierName] {
                    scenario.expectations.append((property.reference, expected))
                } else {
                    throw SourceParseDiagnostic(message: "A property expectation requires a model-owned property handle.", source: override)
                }
            }
            return scenario
        }
        do { components.validationScenarios.append(try declaration()) }
        catch { components.diagnostics.append(error) }
        return true
    }
}
