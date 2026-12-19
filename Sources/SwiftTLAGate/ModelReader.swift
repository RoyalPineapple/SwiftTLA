import SwiftSyntax
import SwiftTLACheckedModel

/// One `@TLAModel` struct to a checked model. A member that is refused is reported and left out;
/// the model is returned only when nothing was refused.
struct ModelReader {
    let file: String
    private(set) var refusals: [Refusal] = []

    /// The enums declared beside the model, at the top of the file.
    let shared: [EnumDeclSyntax]

    init(file: String, shared: [EnumDeclSyntax] = []) {
        self.file = file
        self.shared = shared
    }

    mutating func read(_ declaration: StructDeclSyntax) -> Model? {
        var expressions = ExprReader(file: file)
        // Types first, so a property can be of an enum declared below it. A file's enum that
        // the model cannot use is refused only if the model names it.
        let nested = declaration.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        for (position, declared) in (shared + nested).enumerated() {
            do throws(Refusal) {
                expressions.enums[declared.name.text] = try EnumReader(expressions: expressions).read(declared)
            } catch where position >= shared.count {
                refusals.append(error)
            } catch {}
        }
        let types = TypeReader(expressions: expressions)
        let statements = StmtReader(expressions: expressions)
        var scope = Scope()
        var constants: [Model.Constant] = []
        var fields: [Model.Field] = []
        var actions: [Model.Action] = []
        var claims: [Model.Claim] = []

        // Stored properties first, so a body can name a property declared below it.
        var computed: [VariableDeclSyntax] = []
        var functions: [FunctionDeclSyntax] = []
        for member in declaration.memberBlock.members {
            do throws(Refusal) {
                if let variable = member.decl.as(VariableDeclSyntax.self) {
                    guard variable.bindings.count == 1, let binding = variable.bindings.first,
                        let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                    else { throw expressions.refuse(variable, "Declare one property per line, with a plain name.") }
                    if binding.accessorBlock != nil {
                        computed.append(variable)
                        continue
                    }
                    let at = expressions.span(variable)
                    var declared: ModelType?
                    if let annotation = binding.typeAnnotation { declared = try types.read(annotation.type) }
                    let isStatic = variable.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
                    let label = Name(name, tla: try rename(variable.attributes, expressions))
                    if isStatic {
                        guard variable.bindingSpecifier.tokenKind == .keyword(.let), let value = binding.initializer?.value else {
                            throw expressions.refuse(variable, "A static property is a constant: `static let name = value`.")
                        }
                        let read = try expressions.read(value, &scope, expecting: declared)
                        constants.append(.init(name: label, value: read, span: at))
                        scope.declare(constant: name, read.type)
                        continue
                    }
                    guard variable.bindingSpecifier.tokenKind == .keyword(.var) else {
                        throw expressions.refuse(variable, "State is a `var`; a value that never changes is `static let`.")
                    }
                    let start: Model.Start
                    let type: ModelType
                    if let value = binding.initializer?.value {
                        if let macro = value.as(MacroExpansionExprSyntax.self), macro.macroName.text == Vocabulary.anyOf {
                            guard macro.arguments.count == 1, let only = macro.arguments.first else {
                                throw expressions.refuse(macro, "Write `#anyOf(collection)`.")
                            }
                            let choices = try expressions.read(only.expression, &scope, expecting: declared.map { .set($0) })
                            guard let element = choices.type.element else { throw expressions.refuse(only, "`#anyOf` takes a collection.") }
                            start = .anyOf(choices)
                            type = declared ?? element
                        } else {
                            let read = try expressions.read(value, &scope, expecting: declared)
                            start = .value(read)
                            type = declared ?? read.type
                        }
                    } else if let declared, case .optional(let wrapped) = declared {
                        // `var x: T?` starts as `nil`, as in Swift.
                        do { start = .value(try Expr.none(wrapped, at: at)) } catch {
                            throw expressions.refuse(variable, error.description)
                        }
                        type = declared
                    } else {
                        throw expressions.refuse(variable, "Give the property its starting value here.")
                    }
                    fields.append(.init(name: label, type: type, start: start, span: at))
                    scope.declare(field: name, type)
                } else if let function = member.decl.as(FunctionDeclSyntax.self) {
                    functions.append(function)
                } else if member.decl.is(EnumDeclSyntax.self) {
                    continue
                } else {
                    throw expressions.refuse(member.decl, "This kind of member is not accepted by the new reader yet.")
                }
            } catch { refusals.append(error) }
        }

        for variable in computed {
            do throws(Refusal) {
                guard variable.attributes.has(Vocabulary.invariant) else {
                    throw expressions.refuse(variable, "A computed property is a claim here and needs `@Invariant`; helpers are not accepted yet.")
                }
                guard let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                    case .getter(let body)? = binding.accessorBlock?.accessors, body.count == 1, let only = body.first?.item.as(ExprSyntax.self)
                else { throw expressions.refuse(variable, "A claim is one expression: `@Invariant var name: Bool { condition }`.") }
                scope.parameters = []
                let condition = try expressions.read(only, &scope, expecting: .bool)
                guard condition.type == .bool else { throw expressions.refuse(only, "A claim is a Bool, not \(condition.type).") }
                claims.append(
                    .init(name: Name(name, tla: try rename(variable.attributes, expressions)), role: .invariant, condition: condition,
                        span: expressions.span(variable)))
            } catch { refusals.append(error) }
        }

        for function in functions {
            do throws(Refusal) {
                guard function.attributes.has(Vocabulary.action) else {
                    throw expressions.refuse(function.name, "Only `@Action` methods are accepted by the new reader yet.")
                }
                guard function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) }), let body = function.body else {
                    throw expressions.refuse(function.name, "An action is a `mutating func` with a body.")
                }
                guard function.signature.returnClause == nil, function.signature.effectSpecifiers?.asyncSpecifier == nil else {
                    throw expressions.refuse(function.signature, "An action returns nothing and is not `async`.")
                }
                var parameters: [Model.Parameter] = []
                scope.parameters = []
                for parameter in function.signature.parameterClause.parameters {
                    let name = (parameter.secondName ?? parameter.firstName).text
                    let type = try types.read(parameter.type)
                    let domain: Model.Domain
                    if let mark = parameter.attributes.attribute(Vocabulary.domain) {
                        guard let arguments = mark.argumentList, arguments.count == 1, let only = arguments.first else {
                            throw expressions.refuse(mark, "Write `@In(values)`.")
                        }
                        // A domain may read state and the parameters before it.
                        let members = try expressions.read(only.expression, &scope, expecting: .set(type))
                        guard members.type.element == type, !members.type.isOptional else {
                            throw expressions.refuse(only, "`\(name)` is \(type) but its values are \(members.type).")
                        }
                        domain = .members(members)
                    } else if type == .bool {
                        domain = .wholeType
                    } else if case .enumeration(let declared) = type, expressions.enums[declared.name]?.isCaseIterable == true {
                        domain = .wholeType
                    } else {
                        throw expressions.refuse(
                            parameter, "Say which values `\(name)` can take with `@In(...)`; only Bool and a `CaseIterable` enum need none.")
                    }
                    parameters.append(.init(name: Name(name), type: type, domain: domain, span: expressions.span(parameter)))
                    scope.parameters.append((name, type))
                }
                var fairness = Model.Fairness.none
                if let mark = function.attributes.attribute(Vocabulary.fair) {
                    fairness = mark.argumentList?.first?.expression.trimmedDescription == ".strong" ? .strong : .weak
                }
                let read = try statements.read(body.statements, &scope)
                actions.append(
                    .init(name: Name(function.name.text, tla: try rename(function.attributes, expressions)), parameters: parameters,
                        fairness: fairness, body: read, span: expressions.span(function)))
            } catch { refusals.append(error) }
        }

        guard refusals.isEmpty else { return nil }
        do {
            return try Model(
                name: Name(declaration.name.text, tla: try rename(declaration.attributes, expressions)), span: expressions.span(declaration),
                constants: constants, fields: fields, locals: scope.locals, actions: actions, claims: claims)
        } catch let error as Expr.Malformed {
            // The reader built something the model's own checks reject: a defect here, reported
            // at the struct so it is not lost.
            refusals.append(expressions.refuse(declaration.name, "The reader produced an inconsistent model: \(error.description)."))
        } catch let error as Refusal {
            refusals.append(error)
        } catch {}
        return nil
    }

    /// The name given by `@TLAName("X")`, if the declaration has one.
    private func rename(_ attributes: AttributeListSyntax, _ expressions: ExprReader) throws(Refusal) -> String? {
        guard let mark = attributes.attribute(Vocabulary.rename) else { return nil }
        guard let text = mark.argumentList?.first?.expression.as(StringLiteralExprSyntax.self), text.segments.count == 1,
            let segment = text.segments.first?.as(StringSegmentSyntax.self)
        else { throw expressions.refuse(mark, "Write `@TLAName(\"Name\")`.") }
        return segment.content.text
    }
}
