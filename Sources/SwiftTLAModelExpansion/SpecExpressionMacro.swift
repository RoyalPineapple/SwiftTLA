import SwiftTLANativeCompiler
import SwiftTLACompilerSupport
import Foundation
import SwiftDiagnostics
import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public protocol SpecExpressionExpansion: ExpressionMacro {}
extension SpecExpressionExpansion {
    public static func expansion(
        of original: some FreestandingMacroExpansionSyntax,
        in host: some MacroExpansionContext
    ) throws -> ExprSyntax {
        let node = try AuthoredSwiftSource.complete(original)
        let context: any MacroExpansionContext = original.hasMaximumNestingLevelOverflow
            ? RecoveredExpansionContext(base: host, original: original, reparsed: node) : host
        guard let closure = node.trailingClosure
        else {
            context.diagnose(Diagnostic(
                node: Syntax(node),
                message: SpecExpressionDiagnostic(
                    actual: node.description.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            ))
            return specCall(
                named: StringLiteralExprSyntax(content: "InvalidSpec"),
                body: ClosureExprSyntax(statements: [])
            )
        }

        let enclosing = context.lexicalContext.lazy.compactMap {
            ($0.as(StructDeclSyntax.self)?.name ?? $0.as(EnumDeclSyntax.self)?.name)?.sourceIdentifierName
        }.first
        if node.arguments.first?.label?.text == "running" {
            // The @TLAModel on the enclosing declaration reads the nested models and reports the pair's errors.
            let pair = try PairedSpecificationSyntax.specification(of: node)
            guard let enclosing else { throw ModelMacroError.nonLiteralSpecification }
            let capacity = pair.capacity ?? PairedMachines.defaultCapacity
            return """
                SwiftTLA.TLASpec(_pair: \(literal: enclosing), \(raw: pair.first).self, \(raw: pair.second).self, \
                roles: (\(literal: pair.firstHandle), \(literal: pair.secondHandle)), \
                models: (\(raw: pair.first).spec, \(raw: pair.second).spec), capacity: \(literal: capacity), \(closure))
                """
        }
        let name: StringLiteralExprSyntax
        let header = try SpecTypeHeader.read(node.arguments)
        let effectArguments: [LabeledExprSyntax] = node.arguments.filter { $0.label?.text == "effects" }
        guard effectArguments.count <= 1 else { throw ModelMacroError.multipleEffectDeclarations }
        let effects = effectArguments.first
        let enclosingModel = context.lexicalContext.lazy.compactMap {
            ($0.as(StructDeclSyntax.self)?.name ?? $0.as(EnumDeclSyntax.self)?.name)?.sourceIdentifierName
        }.first
        if let header {
            guard let module = header.name ?? enclosingModel else {
                throw ModelMacroError.nonLiteralSpecification
            }
            name = StringLiteralExprSyntax(content: module)
        } else if effects == nil, let argument = node.arguments.first {
            guard node.arguments.count == 1, argument.label == nil,
                  let literal = argument.expression.as(StringLiteralExprSyntax.self) else {
                context.diagnose(Diagnostic(node: Syntax(node), message: SpecExpressionDiagnostic(
                    actual: node.description.trimmingCharacters(in: .whitespacesAndNewlines)
                )))
                return specCall(named: StringLiteralExprSyntax(content: "InvalidSpec"), body: closure)
            }
            name = literal
        } else if let enclosingModel {
            name = StringLiteralExprSyntax(content: enclosingModel)
        } else {
            context.diagnose(Diagnostic(node: Syntax(node), message: SpecExpressionDiagnostic(
                actual: "an unnamed #spec outside a model"
            )))
            return specCall(named: StringLiteralExprSyntax(content: "InvalidSpec"), body: closure)
        }

        var hasInvariantBinding = false
        for statement in closure.statements {
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               variable.bindings.contains(where: {
                   $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName == "Invariant"
               }) {
                hasInvariantBinding = true
            }
            guard case .expr(let expression) = statement.item,
                  var call = expression.as(FunctionCallExprSyntax.self) else { continue }
            while let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  let base = member.base?.as(FunctionCallExprSyntax.self) {
                call = base
            }
            let reference = call.calledExpression.as(DeclReferenceExprSyntax.self)
            let member = call.calledExpression.as(MemberAccessExprSyntax.self)
            let constructor = reference?.baseName.sourceIdentifierName
                ?? (member?.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "SwiftTLA"
                    ? member?.declName.baseName.sourceIdentifierName : nil)
            if (constructor == "Algorithm" && ParserSession.inlineAlgorithmName(call) == nil) || (constructor == "Validation" && inlineValidationName(in: call) == nil) {
                context.diagnose(Diagnostic(node: Syntax(statement.item), message: BuilderBindingDiagnostic()))
            } else if constructor == "Invariant", call.arguments.isEmpty, call.trailingClosure != nil,
                      member != nil || !hasInvariantBinding {
                context.diagnose(Diagnostic(node: Syntax(statement.item), message: PropertyBindingDiagnostic()))
            }
        }

        let params = ModelSpecificationSyntax.parameterNames(in: closure)
        let hasSeparateScope = header?.hasScope(parameterCount: params.count) == true
        let parameterScope = hasSeparateScope ? params[1] : params.first
        let rewriter = DSLRewriter(context: context, parameterScope: parameterScope)
        var rewritten = rewriter.rewrite(closure).as(ClosureExprSyntax.self) ?? closure
        for item in redundantRegistrations(in: closure) {
            context.diagnose(Diagnostic(node: Syntax(item), message: RedundantRegistrationDiagnostic()))
        }
        let items = specBuilderItems(in: closure)
        if items.count != closure.statements.count {
            var originals = rewritten.statements.makeIterator()
            rewritten.statements = CodeBlockItemListSyntax(items.map { item in
                item.binding == nil ? originals.next()! : item.syntax
            })
        }
        if let header {
            guard let state = header.state else {
                guard let config = header.configuration, params.count == 1 else { throw ModelMacroError.nonLiteralSpecification }
                return ".init(\(name), scoped: { let \(raw: params[0]) = \(raw: config)._parameters.register(in: $0); \(rewritten.statements) })"
            }
            if try header.scopedFields(in: closure) != nil {
                guard header.effects == nil else { throw ModelMacroError.nonLiteralSpecification }
                if let config = header.configuration {
                    guard params.count == 2 else { throw ModelMacroError.nonLiteralSpecification }
                    let (outer, inner) = (params[0], params[1])
                    let scope: ExprSyntax = "\(raw: config)._parameters.register(in: $0)"
                    return "SwiftTLA.TLASpec(\(name), scoped: { let \(raw: outer) = $0; let \(raw: inner) = \(scope); \(rewritten.statements) })"
                }
                guard params.count == 1 else { throw ModelMacroError.nonLiteralSpecification }
                return "SwiftTLA.TLASpec(\(name), scoped: \(rewritten))"
            }
            guard let receiver = params.first, params.count == (header.effects == nil ? 1 : 2) || hasSeparateScope else {
                throw ModelMacroError.nonLiteralSpecification
            }
            let domains = header.domains?.trimmedDescription ?? "()"
            let binding: CodeBlockItemSyntax = "let \(raw: receiver) = \(raw: state)._fields(in: $0, initially: \(raw: domains))\n"
            rewritten.statements.insert(binding, at: rewritten.statements.startIndex)
            if hasSeparateScope {
                let config = header.configuration.map { $0 + "._parameters.register(in: $0)" } ?? "$0"
                let scopeBinding: CodeBlockItemSyntax = "let \(raw: params[1]) = \(raw: config)\n"
                rewritten.statements.insert(scopeBinding, at: rewritten.statements.startIndex)
            }
            if let effects = header.effects {
                let effectBinding: CodeBlockItemSyntax = "let \(raw: params.last!) = $1\n"
                rewritten.statements.insert(effectBinding, at: rewritten.statements.startIndex)
                return "SwiftTLA.TLASpec(\(name), effects: \(raw: effects)Requests.self, scoped: { \(rewritten.statements) })"
            }
            return "SwiftTLA.TLASpec(\(name), scoped: { \(rewritten.statements) })"
        }
        if let effects {
            return ".init(\(name), effects: \(effects.expression), scoped: \(rewritten))"
        }
        return specCall(named: name, body: rewritten)
    }

    private static func specCall(
        named name: some ExprSyntaxProtocol,
        body: ClosureExprSyntax
    ) -> ExprSyntax {
        // Use the macro's result type so caller declarations cannot capture its constructor.
        let arguments: LabeledExprListSyntax
        if body.signature == nil {
            arguments = [
                LabeledExprSyntax(expression: name, trailingComma: .commaToken()),
                LabeledExprSyntax(expression: ExprSyntax(body))
            ]
            return ExprSyntax(FunctionCallExprSyntax(
                calledExpression: ExprSyntax(stringLiteral: ".init"),
                leftParen: .leftParenToken(),
                arguments: arguments,
                rightParen: .rightParenToken()
            ))
        }
        arguments = [
            LabeledExprSyntax(expression: name, trailingComma: .commaToken()),
            LabeledExprSyntax(
                label: .identifier("scoped"),
                colon: .colonToken(),
                expression: ExprSyntax(body)
            )
        ]
        return ExprSyntax(FunctionCallExprSyntax(
            calledExpression: ExprSyntax(stringLiteral: ".init"),
            leftParen: .leftParenToken(),
            arguments: arguments,
            rightParen: .rightParenToken()
        ))
    }

}

private final class DSLRewriter: SyntaxRewriter {
    private let parser = ParserSession()
    private let context: any MacroExpansionContext
    private let parameterScope: String?
    private static let helperNames: Set<String> = [
        "Choose", "Exists", "Fold", "ForAll", "Let", "LetRec", "Select", "Where", "With"
    ]
    private static let stepBuilders: Set<String> = ["Do", "While", "Loop", "Macro", "If", "ElseIf", "Either", "When", "Choose", "With", "Let"]
    private static let memberHelperNames: Set<String> = ["filtering", "forAll", "mapping", "selecting"]

    init(context: some MacroExpansionContext, parameterScope: String?) {
        self.context = context
        self.parameterScope = parameterScope
    }

    override func visit(_ node: VariableDeclSyntax) -> DeclSyntax {
        var visited = super.visit(node).as(VariableDeclSyntax.self) ?? node
        visited.bindings = PatternBindingListSyntax(zip(node.bindings, visited.bindings).map { source, binding in
            var binding = binding
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                  var call = binding.initializer?.value.as(FunctionCallExprSyntax.self) else { return binding }
            let member = call.calledExpression.as(MemberAccessExprSyntax.self)
            if let member, member.declName.baseName.sourceIdentifierName == "parameter" {
                do throws(SourceParseDiagnostic) { _ = try requestedTLAName(call, declaration: name) }
                catch {
                    context.diagnose(Diagnostic(node: Syntax(binding), message: SpecExpressionDiagnostic(actual: error.message)))
                    return binding
                }
            }
            if let member, member.declName.baseName.sourceIdentifierName == "localVar" {
                let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
                guard labels.isEmpty || (labels.count == 1
                    && labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty == false) else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: StateLabelDiagnostic()))
                    return binding
                }
                guard node.bindingSpecifier.text == "let" else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: StateBindingDiagnostic()))
                    return binding
                }
                if call.arguments.contains(where: { $0.label?.text == "_name" }) { return binding }
                let argument = LabeledExprSyntax(label: .identifier("_name"), colon: .colonToken(),
                    expression: StringLiteralExprSyntax(content: name), trailingComma: .commaToken())
                call.arguments = LabeledExprListSyntax([argument] + Array(call.arguments))
                binding.initializer?.value = ExprSyntax(call)
                return binding
            }
            let constructor = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
                ?? (member?.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "SwiftTLA"
                    ? member?.declName.baseName.sourceIdentifierName : nil)
            if constructor == "Instance", call.arguments.first?.label?.text == "of" {
                guard node.bindingSpecifier.text == "let" else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: InstanceBindingDiagnostic()))
                    return binding
                }
                guard let metatype = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
                      metatype.declName.baseName.sourceIdentifierName == "self",
                      let type = metatype.base else { return binding }
                let identity = LabeledExprSyntax(label: .identifier("_name"), colon: .colonToken(),
                    expression: StringLiteralExprSyntax(content: name), trailingComma: .commaToken())
                var arguments = [identity] + Array(call.arguments)
                if !arguments.isEmpty { arguments[arguments.count - 1].trailingComma = .commaToken() }
                arguments.append(argument("_typeName", ExprSyntax(
                    StringLiteralExprSyntax(content: type.trimmedDescription))))
                call.arguments = LabeledExprListSyntax(arguments)
                binding.initializer?.value = ExprSyntax(call)
                return binding
            }
            if constructor == "Symmetry" || constructor == "FairnessProfile" {
                guard node.bindingSpecifier.text == "let" else {
                    if constructor == "Symmetry" {
                        context.diagnose(Diagnostic(node: Syntax(source), message: SymmetryBindingDiagnostic()))
                    } else {
                        context.diagnose(Diagnostic(node: Syntax(source), message: FairnessProfileBindingDiagnostic()))
                    }
                    return binding
                }
                let identity = LabeledExprSyntax(label: .identifier("_name"), colon: .colonToken(),
                    expression: StringLiteralExprSyntax(content: name), trailingComma: .commaToken())
                call.arguments = LabeledExprListSyntax([identity] + Array(call.arguments))
                binding.initializer?.value = ExprSyntax(call)
                return binding
            }
            if let boundCall = addingBuilderBindingName(to: call, name: name) {
                guard node.bindingSpecifier.text == "let" else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: BuilderBindingDiagnostic()))
                    return binding
                }
                binding.initializer?.value = ExprSyntax(boundCall)
                return binding
            }
            if let constructor, (constructor == "Expect" || completePropertyConstructors.contains(constructor)),
               !parser.isMissingPropertyCondition(call),
               call.arguments.first?.expression.is(StringLiteralExprSyntax.self) != true || call.arguments.first?.label != nil {
                guard node.bindingSpecifier.text == "let" else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: PropertyBindingDiagnostic()))
                    return binding
                }
                call.leftParen = .leftParenToken()
                call.arguments = LabeledExprListSyntax([LabeledExprSyntax(expression: StringLiteralExprSyntax(content: name),
                    trailingComma: call.arguments.isEmpty ? nil : .commaToken())] + Array(call.arguments))
                call.rightParen = .rightParenToken()
                binding.initializer?.value = ExprSyntax(call)
                return binding
            }
            if constructor == "Refinement" {
                guard node.bindingSpecifier.text == "let" else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: PropertyBindingDiagnostic()))
                    return binding
                }
                let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
                let label = labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
                guard labels.isEmpty || (labels.count == 1 && label?.isEmpty == false) else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: PropertyLabelDiagnostic()))
                    return binding
                }
                let argument = LabeledExprSyntax(label: .identifier("_name"), colon: .colonToken(),
                    expression: StringLiteralExprSyntax(content: name), trailingComma: .commaToken())
                call.arguments = LabeledExprListSyntax([argument] + Array(call.arguments))
                binding.initializer?.value = ExprSyntax(call)
                return binding
            }
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  ["parameter", "checkingRegister"].contains(member.declName.baseName.sourceIdentifierName),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == parameterScope else { return binding }
            if member.declName.baseName.sourceIdentifierName == "parameter" {
                let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
                guard labels.isEmpty || (labels.count == 1
                    && labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty == false) else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: ParameterLabelDiagnostic()))
                    return binding
                }
            }
            guard node.bindingSpecifier.text == "let" else {
                if member.declName.baseName.sourceIdentifierName == "checkingRegister" {
                    context.diagnose(Diagnostic(node: Syntax(source), message: CheckingRegisterBindingDiagnostic()))
                } else {
                    context.diagnose(Diagnostic(node: Syntax(source), message: ParameterBindingDiagnostic()))
                }
                return binding
            }
            var arguments = Array(call.arguments)
            if !arguments.isEmpty { arguments[arguments.count - 1].trailingComma = .commaToken() }
            arguments.append(LabeledExprSyntax(label: .identifier("_name"), colon: .colonToken(),
                expression: StringLiteralExprSyntax(content: name), trailingComma: .commaToken()))
            arguments.append(argument("_sourceOffset", ExprSyntax(stringLiteral: String(source.positionAfterSkippingLeadingTrivia.utf8Offset)))
                .with(\.trailingComma, .commaToken()))
            arguments.append(argument("_sourceLength", ExprSyntax(stringLiteral: String(source.trimmedDescription.utf8.count))))
            call.arguments = LabeledExprListSyntax(arguments)
            binding.initializer?.value = ExprSyntax(call)
            return binding
        })
        return DeclSyntax(visited)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
        if StateCopySyntax.matches(node) {
            do throws(StateCopySyntax.Problem) {
                let enclosingModel = context.lexicalContext.contains { scope in
                    let attributes = scope.as(StructDeclSyntax.self)?.attributes ?? scope.as(EnumDeclSyntax.self)?.attributes
                    return attributes?.contains {
                        guard let type = $0.as(AttributeSyntax.self)?.attributeName else { return false }
                        return type.as(IdentifierTypeSyntax.self)?.name.text == "TLAModel"
                            || type.as(MemberTypeSyntax.self)?.name.text == "TLAModel"
                    } == true
                }
                guard enclosingModel else {
                    throw StateCopySyntax.Problem(node: Syntax(node), message: "A field-copy step needs the State generated by its enclosing @TLAModel.")
                }
                _ = try StateCopySyntax.fields(in: node)
            } catch {
                context.diagnose(Diagnostic(node: error.node, message: error))
            }
        }
        if let kind = parser.compilerGrammarName(in: node.calledExpression),
           completePropertyConstructors.contains(kind) {
            let labels: [LabeledExprSyntax] = node.arguments.filter { $0.label?.text == "label" }
            if !labels.isEmpty && (labels.count != 1 || labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty != false) {
                context.diagnose(Diagnostic(node: Syntax(node), message: PropertyLabelDiagnostic()))
            }
        }
        var visited = super.visit(node).as(FunctionCallExprSyntax.self) ?? node
        if ["Algorithm", "Each", "Process"].contains(parser.compilerGrammarName(in: node.calledExpression) ?? ""),
           let original = ModelSpecificationSyntax.algorithmBody(node) {
            for item in redundantRegistrations(in: original, algorithm: true) {
                context.diagnose(Diagnostic(node: Syntax(item), message: RedundantRegistrationDiagnostic()))
            }
            let items = specBuilderItems(in: original, algorithm: true)
            if items.count != original.statements.count, var body = ModelSpecificationSyntax.algorithmBody(visited) {
                var statements = body.statements.makeIterator()
                body.statements = CodeBlockItemListSyntax(items.map { $0.binding == nil ? statements.next()! : $0.syntax })
                if visited.trailingClosure != nil {
                    visited.trailingClosure = body
                } else if let index = visited.arguments.firstIndex(where: { $0.label?.text == "scoped" }) {
                    visited.arguments[index].expression = ExprSyntax(body)
                }
            }
        }
        if let name = helperName(in: node), name == "Bind" || name == "Map",
           visited.arguments.contains(where: { $0.label?.text == "_fieldName" }) == false,
           let keyPath = node.arguments.first?.expression.as(KeyPathExprSyntax.self),
           keyPath.root == nil, keyPath.components.count == 1,
           let field = keyPath.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
           field.genericArgumentClause == nil {
            var arguments = Array(visited.arguments)
            if !arguments.isEmpty { arguments[arguments.count - 1].trailingComma = .commaToken() }
            arguments.append(argument("_fieldName", ExprSyntax(
                StringLiteralExprSyntax(content: field.declName.baseName.sourceIdentifierName))))
            visited.arguments = LabeledExprListSyntax(arguments)
        }
        if helperName(in: node) == "Do", node.arguments.contains(where: { $0.label?.text == "over" }),
           let closure = node.trailingClosure {
            let names: [String]
            switch closure.signature?.parameterClause {
            case .simpleInput(let list): names = list.map { $0.name.sourceIdentifierName }
            case .parameterClause(let clause): names = clause.parameters.map {
                $0.secondName?.sourceIdentifierName ?? $0.firstName.sourceIdentifierName
            }
            case nil: names = []
            }
            let labels = names.count == 1 ? ["_name"] : ["_firstName", "_secondName", "_thirdName"]
            if (1...3).contains(names.count) {
                var arguments = Array(visited.arguments)
                for (label, name) in zip(labels, names) {
                    if !arguments.isEmpty { arguments[arguments.count - 1].trailingComma = .commaToken() }
                    arguments.append(argument(label, ExprSyntax(StringLiteralExprSyntax(content: name))))
                }
                visited.arguments = LabeledExprListSyntax(arguments)
            }
        }
        if let name = helperName(in: node), Self.stepBuilders.contains(name) {
            if let original = node.trailingClosure, let body = visited.trailingClosure {
                visited.trailingClosure = body.with(\.statements,
                    savingBindings(Array(body.statements), original: Array(original.statements)))
            }
            visited.additionalTrailingClosures = MultipleTrailingClosureElementListSyntax(
                zip(node.additionalTrailingClosures, visited.additionalTrailingClosures).map { original, current in
                    var result = current
                    result.closure.statements = savingBindings(Array(current.closure.statements),
                        original: Array(original.closure.statements))
                    return result
                })
        }
        let hasClosure = visited.trailingClosure != nil
            || visited.arguments.contains { $0.expression.is(ClosureExprSyntax.self) }
        guard let location = context.location(of: node),
              let name = helperName(in: visited),
              Self.helperNames.contains(name) || (Self.memberHelperNames.contains(name) && hasClosure),
              visited.arguments.contains(where: { $0.label?.text == "file" }) == false
        else {
            return ExprSyntax(visited)
        }

        var arguments = Array(visited.arguments)
        let insertionIndex = name == "LetRec"
            ? arguments.firstIndex(where: { $0.label?.text == "in" }) ?? arguments.endIndex
            : arguments.firstIndex(where: { $0.expression.is(ClosureExprSyntax.self) }) ?? arguments.endIndex
        arguments.insert(argument("file", location.file), at: insertionIndex)
        arguments.insert(argument("line", location.line), at: insertionIndex + 1)
        arguments.insert(argument("column", location.column), at: insertionIndex + 2)
        for index in arguments.indices {
            arguments[index].trailingComma = index == arguments.indices.last ? nil : .commaToken()
        }

        return ExprSyntax(visited
            .with(\.leftParen, visited.leftParen ?? .leftParenToken())
            .with(\.arguments, LabeledExprListSyntax(arguments))
            .with(\.rightParen, visited.rightParen ?? .rightParenToken()))
    }

    /// Reuses the existing scoped value binding so built specifications and
    /// generated machines give a Swift `let` the same snapshot semantics.
    private func savingBindings(
        _ items: [CodeBlockItemSyntax],
        original sources: [CodeBlockItemSyntax]
    ) -> CodeBlockItemListSyntax {
        guard let index = items.firstIndex(where: { $0.item.as(VariableDeclSyntax.self) != nil }),
              let declaration = items[index].item.as(VariableDeclSyntax.self)
        else { return CodeBlockItemListSyntax(items) }
        guard declaration.bindingSpecifier.text == "let",
              declaration.bindings.count == 1,
              let binding = declaration.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self),
              binding.initializer != nil,
              let location = context.location(of: sources[index])
        else {
            context.diagnose(Diagnostic(node: Syntax(sources[index]), message: StepBindingDiagnostic()))
            return CodeBlockItemListSyntax(items)
        }
        let rest = savingBindings(Array(items.dropFirst(index + 1)),
            original: Array(sources.dropFirst(index + 1)))
        var prefix = Array(items.prefix(index))
        // Keep each initializer as its own inference boundary. Inlining it into
        // nested generic Let calls makes Swift solve the whole step at once.
        // Named after the binding it saves, not by the host's unique-name scheme, so every driver writes the same
        // name. Swift allows one binding of a name per scope, so the temporary is unique where it is declared.
        let temporary = TokenSyntax.identifier("_swiftTLASaved_" + name.identifier.sourceIdentifierName)
        var savedBinding = binding
        var savedName = name
        savedName.identifier = temporary.with(\.leadingTrivia, name.identifier.leadingTrivia)
            .with(\.trailingTrivia, name.identifier.trailingTrivia)
        savedBinding.pattern = PatternSyntax(savedName)
        var savedDeclaration = declaration
        savedDeclaration.bindings = PatternBindingListSyntax([savedBinding])
        savedDeclaration.trailingTrivia = .newline
        prefix.append(CodeBlockItemSyntax(item: .decl(DeclSyntax(savedDeclaration))))
        let value = ExprSyntax(DeclReferenceExprSyntax(baseName: temporary))
        let saved: ExprSyntax = """
        Let(\(value), file: \(location.file), line: \(location.line), column: \(location.column)) { \(name) in
            \(rest)
        }
        """
        return CodeBlockItemListSyntax(prefix + [CodeBlockItemSyntax(item: .expr(saved))])
    }

    private func helperName(in call: FunctionCallExprSyntax) -> String? {
        let expression = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression
            ?? call.calledExpression
        return expression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
            ?? expression.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName
    }

    private func addingBuilderBindingName(to call: FunctionCallExprSyntax, name: String) -> FunctionCallExprSyntax? {
        let path = ParserSession.sourceTypePath(call.calledExpression)
        if let constructor = path?.last, path == [constructor] || path == ["SwiftTLA", constructor],
           constructor == "Algorithm" || constructor == "Validation" {
            guard call.arguments.first?.label != nil || call.arguments.isEmpty else {
                if constructor == "Validation" {
                    context.diagnose(Diagnostic(node: Syntax(call), message: BuilderBindingDiagnostic()))
                }
                return nil
            }
            let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
            if labels.count > 1 || (labels.first != nil
                && labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty != false) {
                context.diagnose(Diagnostic(node: Syntax(call), message: BuilderLabelDiagnostic()))
            }
            var result = call
            let identity = LabeledExprSyntax(label: .identifier("_name"), colon: .colonToken(),
                expression: StringLiteralExprSyntax(content: name), trailingComma: .commaToken())
            result.arguments = LabeledExprListSyntax([identity] + Array(call.arguments))
            result.leftParen = result.leftParen ?? .leftParenToken()
            result.rightParen = result.rightParen ?? .rightParenToken()
            return result
        }
        guard var member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(FunctionCallExprSyntax.self),
              let updatedBase = addingBuilderBindingName(to: base, name: name) else { return nil }
        member.base = ExprSyntax(updatedBase)
        var result = call
        result.calledExpression = ExprSyntax(member)
        return result
    }

    private func argument(_ label: String, _ expression: ExprSyntax) -> LabeledExprSyntax {
        LabeledExprSyntax(
            label: .identifier(label),
            colon: .colonToken(),
            expression: expression
        )
    }
}

private struct SpecExpressionDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-spec-expression")
    let severity: DiagnosticSeverity = .error
    let actual: String

    var message: String {
        "What failed: #spec invocation could not be parsed. Where: this #spec expression. "
            + "Expected: a builder closure in a model, with an optional string literal module name. "
            + "Actual: \(actual). "
            + "Next safe action: write #spec { ... } in a model, or #spec(\"Name\") { ... }, and compile again."
    }
}

private struct StepBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-step-binding")
    let severity: DiagnosticSeverity = .error
    let message = "A step binding must be one named let with an initializer. Use Assign to update machine state."
}

private struct ParameterBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-parameter-binding")
    let severity: DiagnosticSeverity = .error
    let message = "A model parameter must be an immutable named let binding in the specification scope."
}

private struct CheckingRegisterBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-checking-register-binding")
    let severity: DiagnosticSeverity = .error
    let message = "A checking register must be an immutable named let binding in the specification scope."
}

private struct StateBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-state-binding")
    let severity: DiagnosticSeverity = .error
    let message = "A state handle must be an immutable named let binding. Use Assign to update its value."
}

private struct StateLabelDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-state-label")
    let severity: DiagnosticSeverity = .error
    let message = "A state label requires one nonempty string literal without interpolation."
}

private struct ParameterLabelDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-parameter-label")
    let severity: DiagnosticSeverity = .error
    let message = "A parameter label requires one nonempty string literal without interpolation."
}

private struct PropertyBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-property-binding")
    let severity: DiagnosticSeverity = .error
    let message = "A property with an inferred name requires an immutable named let binding."
}

private struct BuilderBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-builder-binding")
    let severity: DiagnosticSeverity = .error
    let message = "Use an immutable let binding for Algorithm or Validation, or supply a literal name directly inside #spec."
}

private struct InstanceBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-generated-instance-binding")
    let severity: DiagnosticSeverity = .error
    let message = "A generated-model Instance requires an immutable named let binding inside #spec."
}

private struct SymmetryBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-symmetry-binding")
    let severity: DiagnosticSeverity = .error
    let message = "Symmetry requires an immutable named let binding inside #spec."
}

private struct FairnessProfileBindingDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-fairness-profile-binding")
    let severity: DiagnosticSeverity = .error
    let message = "FairnessProfile requires an immutable named let binding inside #spec."
}

private struct RedundantRegistrationDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "redundant-registration")
    let severity: DiagnosticSeverity = .error
    let message = "The let binding already registers this declaration. Remove the bare name."
}

private struct BuilderLabelDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-builder-label")
    let severity: DiagnosticSeverity = .error
    let message = "An Algorithm or Validation label requires one nonempty string literal without interpolation."
}

private struct PropertyLabelDiagnostic: DiagnosticMessage {
    let diagnosticID = MessageID(domain: "SwiftTLA", id: "invalid-property-label")
    let severity: DiagnosticSeverity = .error
    let message = "A property label requires one nonempty string literal without interpolation."
}
