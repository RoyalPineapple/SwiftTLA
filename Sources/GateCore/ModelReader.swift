import SwiftOperators
import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLAOutputGraph

/// One `@TLAModel` struct to a checked model. A member that is refused is reported and left out;
/// the model is returned only when nothing was refused.
struct ModelReader {
    let file: String
    private(set) var refusals: [Refusal] = []
    /// Values for settings, by name, as Swift text.
    var values: [String: String] = [:]
    /// The bound on each property that holds copies, by its name, as `#check` takes `copies: [\.lights: 3]`.
    var copies: [String: Int] = [:]
    var declarationFiles: [SyntaxIdentifier: String] = [:]

    /// The target’s file-level enum and struct declarations.
    let shared: [EnumDeclSyntax]
    let sharedStructs: [StructDeclSyntax]
    /// The models already read, by type name, as another model holds them.
    var members: [String: Member] = [:]

    init(file: String, shared: [EnumDeclSyntax] = [], sharedStructs: [StructDeclSyntax] = []) {
        self.file = file
        self.shared = shared
        self.sharedStructs = sharedStructs
    }

    /// The model to export, and the same model as another model holds it.
    struct Read {
        let model: Model
        let member: Member
    }

    mutating func read(_ declaration: StructDeclSyntax) -> Read? {
        var expressions = ExprReader(file: file, modelName: declaration.name.text, declarationFiles: declarationFiles)
        // A struct may contain an enum and an enum may carry a struct declared later.
        let nested = declaration.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        let ownStructs = declaration.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
        let enums = shared + nested
        var waiting = enums.map(DeclSyntax.init) + (sharedStructs + ownStructs).map(DeclSyntax.init)
        var problems: [SyntaxIdentifier: Refusal] = [:]
        while !waiting.isEmpty {
            let count = waiting.count
            waiting = waiting.filter { node in
                do throws(Refusal) {
                    if let item = node.as(EnumDeclSyntax.self) {
                        expressions.enums[item.name.text] = try EnumReader(expressions: expressions).read(item)
                    } else if let item = node.as(StructDeclSyntax.self) {
                        expressions.records[item.name.text] = try RecordReader(expressions: expressions).read(item)
                    }
                    return false
                } catch {
                    problems[node.id] = error
                    return true
                }
            }
            if waiting.count == count { break }
        }
        let own = Set(nested.map(\.id) + ownStructs.map(\.id))
        for node in waiting where own.contains(node.id) {
            if let problem = problems[node.id] { refusals.append(problem) }
        }
        // Other names for those types, in the order written: one may use another above it.
        for member in declaration.memberBlock.members {
            guard let alias = member.decl.as(TypeAliasDeclSyntax.self) else { continue }
            do throws(Refusal) {
                guard alias.genericParameterClause == nil else { throw expressions.refuse(alias.name, "A generic `typealias` is not in the subset.") }
                expressions.aliases[alias.name.text] = try TypeReader(expressions: expressions).read(alias.initializer.value)
            } catch { refusals.append(error) }
        }
        let types = TypeReader(expressions: expressions)
        var statements = StmtReader(expressions: expressions)
        var scope = Scope()
        var constants: [Model.Constant] = []
        var fields: [Model.Field] = []
        var settings: [Model.Setting] = []
        var initializers: [InitializerDeclSyntax] = []
        // A property and how it starts; `nil` until its default or `init` says.
        struct Slot {
            let name: Name, type: ModelType
            var start: Model.Start?
            let at: SourceSpan, node: VariableDeclSyntax
        }
        var slots: [Slot] = []
        var actions: [Model.Action] = []
        var claims: [Model.Claim] = []
        struct Declared {
            let name: String, field: FieldID, member: Member, node: VariableDeclSyntax, queues: Held.Queues?
            /// Copies of the member keyed by `MemberID`, rather than one member.
            var copies = false
        }
        var owned: [Declared] = []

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
                    let linked = variable.attributes.attribute(Vocabulary.linked)
                    if linked != nil || variable.attributes.has(Vocabulary.owned) {
                        let member: Member
                        let key: ModelType?
                        if let dictionary = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self) {
                            guard let held = dictionary.value.as(IdentifierTypeSyntax.self), held.genericArgumentClause == nil,
                                try types.read(dictionary.key) == .identifier(held.name.text),
                                let empty = binding.initializer?.value.as(DictionaryExprSyntax.self), empty.content.is(TokenSyntax.self)
                            else { throw expressions.refuse(variable, "Hold copies of a member as `[MemberID<Model>: Model] = [:]`.") }
                            guard let found = members[held.name.text] else {
                                throw expressions.refuse(held, "'\(held.name.text)' is not a model the gate accepted.")
                            }
                            guard found.model.takes.isEmpty else {
                                throw expressions.refuse(variable, "A copy cannot hold members with deliveries.")
                            }
                            member = found
                            key = .identifier(held.name.text)
                        } else {
                            guard let made = binding.initializer?.value.as(FunctionCallExprSyntax.self), made.arguments.isEmpty,
                                made.trailingClosure == nil, let type = made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
                            else { throw expressions.refuse(variable, "A member starts here as `Model()`.") }
                            guard let found = members[type] else {
                                throw expressions.refuse(made, "`\(type)` is not a `@TLAModel` the gate accepted, so it cannot be a member.")
                            }
                            member = found
                            key = nil
                        }
                        let door = linked == nil ? name : "$" + name
                        func store(_ label: Name, _ type: ModelType, start: Expr?) throws(Refusal) -> FieldID {
                            var value = start
                            if let key {
                                do { value = try .dictionaryLiteral([], key: key, value: type, at: at) } catch {
                                    throw expressions.refuse(variable, error.description)
                                }
                            }
                            let stored = key.map { ModelType.dictionary($0, type) } ?? type
                            slots.append(Slot(name: label, type: stored, start: value.map { .value($0) }, at: at, node: variable))
                            scope.declare(field: label.swift, stored)
                            return FieldID(slots.count - 1)
                        }
                        let field = try store(Name(door, tla: linked == nil ? nil : name), .record(member.record), start: nil)
                        guard let linked else {
                            owned.append(.init(name: name, field: field, member: member, node: variable, queues: nil, copies: key != nil))
                            continue
                        }
                        // `@Linked(capacity: 2)`: room for that many messages each way. One by default.
                        var capacity = 1
                        if let arguments = linked.argumentList {
                            guard arguments.count == 1, let only = arguments.first, only.label?.text == "capacity",
                                let literal = only.expression.as(IntegerLiteralExprSyntax.self), let value = Int(literal.literal.text), value > 0
                            else { throw expressions.refuse(linked, "Write `@Linked(capacity: n)` with a positive number.") }
                            capacity = value
                        }
                        func queue(_ part: String, _ element: ModelType) throws(Refusal) -> FieldID {
                            guard let empty = try? Expr.arrayLiteral([], of: element, at: at) else {
                                throw expressions.refuse(variable, "A queue of \(element) cannot be made.")
                            }
                            return try store(Name("\(door).\(part)", tla: "\(name)_\(part)"), empty.type, start: empty)
                        }
                        let inbox = try queue("inbox", .enumeration(member.inputs))
                        var outbox: FieldID?
                        if let outputs = member.outputs, case .array(let element) = member.model.fields[outputs.index].type {
                            outbox = try queue("outbox", element)
                        }
                        owned.append(.init(name: door, field: field, member: member, node: variable,
                            queues: .init(inbox: inbox, outbox: outbox, capacity: capacity), copies: key != nil))
                        continue
                    }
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
                    if variable.bindingSpecifier.tokenKind == .keyword(.let) {
                        // `let name = value` never changes: a constant. `let name: Type` is given
                        // when the model is made: a setting.
                        if let value = binding.initializer?.value {
                            let read = try expressions.read(value, &scope, expecting: declared)
                            constants.append(.init(name: label, value: read, span: at))
                            scope.declare(constant: name, read.type)
                            continue
                        }
                        guard let declared else { throw expressions.refuse(variable, "Write the type: `let \(name): Type`.") }
                        var given: Expr?
                        if let text = values[name] {
                            // A bad value is reported and the setting stays, so nothing else is refused for it.
                            let parsed = Parser.parse(source: text)
                            let folded = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
                            var empty = Scope()
                            if folded.statements.count == 1, let value = folded.statements.first?.item.as(ExprSyntax.self),
                                let read = try? expressions.read(value, &empty, expecting: declared), read.type == declared {
                                given = read
                            } else {
                                refusals.append(expressions.refuse(variable, "The value given for `\(name)` (\(text)) is not \(declared)."))
                            }
                        }
                        settings.append(.init(name: label, type: declared, value: given, span: at))
                        scope.declare(setting: name, declared)
                        continue
                    }
                    var start: Model.Start?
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
                    } else if let declared {
                        // `init` gives it.
                        type = declared
                    } else {
                        throw expressions.refuse(variable, "Give the property its starting value here, or its type here and its value in `init`.")
                    }
                    slots.append(Slot(name: label, type: type, start: start, at: at, node: variable))
                    scope.declare(field: name, type)
                } else if let function = member.decl.as(FunctionDeclSyntax.self) {
                    functions.append(function)
                } else if let initializer = member.decl.as(InitializerDeclSyntax.self) {
                    initializers.append(initializer)
                } else if member.decl.is(EnumDeclSyntax.self) || member.decl.is(StructDeclSyntax.self) || member.decl.is(TypeAliasDeclSyntax.self) {
                    continue
                } else {
                    throw expressions.refuse(member.decl, "This kind of member is not accepted by the new reader yet.")
                }
            } catch { refusals.append(error) }
        }

        /// `@In` parameters: each with the values it can take. Leaves them in scope.
        func domains(_ list: FunctionParameterListSyntax) throws(Refusal) -> [Model.Parameter] {
            var parameters: [Model.Parameter] = []
            scope.parameters = []
            for parameter in list {
                let name = (parameter.secondName ?? parameter.firstName).text
                let type = try types.read(parameter.type)
                let domain: Model.Domain
                if let mark = parameter.attributes.attribute(Vocabulary.domain) {
                    guard let arguments = mark.argumentList, arguments.count == 1, let only = arguments.first else {
                        throw expressions.refuse(mark, "Write `@In(values)`.")
                    }
                    // `@In(\Self.name)` names a property of the model; it reads the same as `@In(name)`.
                    var values = only.expression
                    if let path = values.as(KeyPathExprSyntax.self), path.components.count == 1,
                        let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self) {
                        values = ExprSyntax(DeclReferenceExprSyntax(baseName: property.declName.baseName))
                    }
                    // A domain may read state and the parameters before it.
                    var members = try expressions.read(values, &scope, expecting: .set(type))
                    if case .array = members.type {
                        do { members = try Expr.apply(.arrayElements, [members], at: members.span) } catch {
                            throw expressions.refuse(only, error.description)
                        }
                    }
                    guard members.type == .set(type) else {
                        throw expressions.refuse(only, "`\(name)` is \(type) but its values are \(members.type).")
                    }
                    domain = .members(members)
                } else if type == .bool {
                    domain = .wholeType
                } else if case .identifier = type {
                    // Every id of the check's pool.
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
            return parameters
        }
        /// The body of `@Temporal`: `.eventually(p)`, `.always(p)`, `.alwaysEventually(p)`, `.eventuallyAlways(p)`, `.leadsTo(p, q)`.
        func shape(_ body: CodeBlockItemListSyntax, _ node: some SyntaxProtocol) throws(Refusal) -> Model.Temporal.Shape {
            var value = body.first?.item.as(ExprSyntax.self)
            if let returned = body.first?.item.as(ReturnStmtSyntax.self) { value = returned.expression }
            let form = "A temporal claim is `.always(p)`, `.eventually(p)`, `.alwaysEventually(p)`, `.eventuallyAlways(p)` or `.leadsTo(p, q)`."
            guard body.count == 1, let call = value?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                let callee = call.calledExpression.as(MemberAccessExprSyntax.self), callee.base == nil,
                call.arguments.allSatisfy({ $0.label == nil })
            else { throw expressions.refuse(node, form) }
            var conditions: [Expr] = []
            for argument in call.arguments {
                let read = try expressions.read(argument.expression, &scope, expecting: .bool)
                guard read.type == .bool else { throw expressions.refuse(argument, "This is \(read.type), not a Bool.") }
                conditions.append(read)
            }
            switch (callee.declName.baseName.text, conditions.count) {
            case ("always", 1): return .always(conditions[0])
            case ("eventually", 1): return .eventually(conditions[0])
            case ("alwaysEventually", 1): return .alwaysEventually(conditions[0])
            case ("eventuallyAlways", 1): return .eventuallyAlways(conditions[0])
            case ("leadsTo", 2): return .leadsTo(conditions[0], conditions[1])
            default: throw expressions.refuse(call, form)
            }
        }
        var temporals: [Model.Temporal] = []
        // Helpers: what each one takes and gives first, so their bodies can call each other.
        var helpers: [Model.Helper?] = []
        var pending: [(index: Int, body: CodeBlockItemListSyntax, node: Syntax, tla: String?)] = []
        func declare(
            _ name: String, _ labels: [String?]?, _ parameters: [(name: String, type: ModelType)], _ result: ModelType,
            _ body: CodeBlockItemListSyntax, _ node: some SyntaxProtocol, _ marks: AttributeListSyntax
        ) throws(Refusal) {
            guard scope.member(name, at: expressions.span(node)) == nil, scope.function(name) == nil else {
                throw expressions.refuse(node, "`\(name)` is declared twice; a function has one form in the subset.")
            }
            scope.declare(helper: .init(name: name, labels: labels, types: parameters.map(\.type), result: result))
            pending.append((helpers.count, body, Syntax(node), try rename(marks, expressions)))
            helpers.append(nil)
        }
        // Each member: its helpers and claims carried in, and its starting state.
        var holding = Holding()
        for declared in owned {
            let (name, field, member, node, queues) = (declared.name, declared.field, declared.member, declared.node, declared.queues)
            do throws(Refusal) {
                var held = Held(name: name, field: field, member: member, helperBase: helpers.count, queues: queues)
                if declared.copies {
                    // What the member's code reads as its own state is the copy under this id, for each id the
                    // dictionary holds.
                    held.copies = scope.block { (inner: inout Scope) in
                        let type = ModelType.identifier(member.model.name.swift)
                        return Held.Copies(key: inner.bind("id", type, at: expressions.span(node)), type: type)
                    }
                }
                let name = queues == nil ? name : String(name.dropFirst())
                let at = expressions.span(node)
                guard member.model.settings.isEmpty else { throw expressions.refuse(node, "A member made with values is not exported to TLA+ yet.") }
                guard member.model.temporals.isEmpty else {
                    throw expressions.refuse(node, "A member with temporal claims is not exported to TLA+ yet.")
                }
                func carried(_ value: Expr, parameters: [Model.Helper.Parameter] = []) -> Expr {
                    let locals = Held.fresh(Stmt.locals(in: [.when(value, value.span)]), of: member.model, &scope)
                    return value.moved(held.move(parameter: { id, span in .parameter(id, parameters[id.index].type, at: span) },
                        local: { locals[$0]! }))
                }
                let outputs = member.outputs.map(\.index)
                for helper in member.model.helpers {
                    guard !declared.copies else { throw expressions.refuse(node, "A member with helpers is not exported in copies yet.") }
                    guard outputs.map({ !helper.value.readFields.contains($0) }) ?? true else {
                        throw expressions.refuse(node, "`\(helper.name.swift)` of `\(name)` reads its outputs; that is not exported yet.")
                    }
                    let label = "\(name).\(helper.name.swift)"
                    scope.declare(helper: .init(name: label, labels: nil, types: helper.parameters.map(\.type), result: helper.value.type))
                    helpers.append(.init(name: Name(label, tla: "\(name)_\(helper.name.tla ?? helper.name.swift)"), parameters: helper.parameters,
                        value: carried(helper.value, parameters: helper.parameters), span: helper.span))
                }
                var values: [Expr] = []
                for (index, part) in member.model.fields.enumerated() where member.positions[index] != nil {
                    guard case .value(let value) = part.start else {
                        throw expressions.refuse(node, "A member that starts with `#anyOf` is not exported to TLA+ yet.")
                    }
                    values.append(carried(value))
                }
                do {
                    let start = try Expr.record(member.record, values, at: at)
                    if declared.copies { held.copies?.fresh = start } else { slots[field.index].start = .value(start) }
                } catch {
                    throw expressions.refuse(node, error.description)
                }
                for claim in member.model.claims {
                    guard outputs.map({ !claim.condition.readFields.contains($0) }) ?? true else {
                        throw expressions.refuse(node, "`\(claim.name.swift)` of `\(name)` reads its outputs; that is not exported yet.")
                    }
                    var condition = carried(claim.condition)
                    if let copies = held.copies {
                        // Each copy's claim holds of every copy the dictionary has.
                        do {
                            let keys = try Expr.apply(.dictKeys, [.field(field, held.fieldType, at: claim.span)], at: claim.span)
                            condition = try .quantified(.allSatisfy, copies.key, over: keys, body: condition, at: claim.span)
                        } catch { throw expressions.refuse(node, error.description) }
                    }
                    claims.append(.init(name: Name("\(name).\(claim.name.swift)", tla: "\(name)_\(claim.name.tla ?? claim.name.swift)"),
                        role: claim.role, condition: condition, span: claim.span))
                }
                holding.owned[held.name] = held
            } catch { refusals.append(error) }
        }

        var others: [VariableDeclSyntax] = []
        for variable in computed {
            do throws(Refusal) {
                if !variable.attributes.unknown(besides: [Vocabulary.rename]).isEmpty {
                    others.append(variable)
                    continue
                }
                guard let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                    case .getter(let body)? = binding.accessorBlock?.accessors, let annotation = binding.typeAnnotation
                else { throw expressions.refuse(variable, "A computed property is `var name: Type { value }` in the subset.") }
                try declare(name, nil, [], try types.read(annotation.type), body, variable, variable.attributes)
            } catch { refusals.append(error) }
        }
        var steps: [FunctionDeclSyntax] = []
        var temporalFunctions: [FunctionDeclSyntax] = []
        var signatures: [Int: [(name: String, type: ModelType)]] = [:]
        for function in functions {
            do throws(Refusal) {
                if let mark = function.attributes.attribute(Vocabulary.outputs) {
                    let form = "Write `@Outputs(of: \\Self.member)`."
                    guard let arguments = mark.argumentList, arguments.count == 1, let only = arguments.first, only.label?.text == "of",
                        let path = only.expression.as(KeyPathExprSyntax.self), path.components.count == 1,
                        let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self)
                    else { throw expressions.refuse(mark, form) }
                    let name = property.declName.baseName.text
                    guard owned.contains(where: { $0.name == name }) else {
                        throw expressions.refuse(property, "`\(name)` is not a member of this model.")
                    }
                    guard holding.handlers[name] == nil else { throw expressions.refuse(mark, "`\(name)` has one `@Outputs(of:)` method.") }
                    holding.handlers[name] = function
                    continue
                }
                if function.attributes.has(Vocabulary.action) {
                    steps.append(function)
                    continue
                }
                if function.attributes.has(Vocabulary.temporal) {
                    temporalFunctions.append(function)
                    continue
                }
                if let mark = function.attributes.unknown(besides: [Vocabulary.rename]).first {
                    throw expressions.refuse(mark, "`@\(mark.attributeName.trimmedDescription)` on a function is not accepted by the new reader yet.")
                }
                guard !function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) }), let body = function.body,
                    let result = function.signature.returnClause?.type, function.signature.effectSpecifiers == nil,
                    function.genericParameterClause == nil
                else {
                    throw expressions.refuse(function.name, "A function that is not an `@Action` returns a value and changes nothing, in the subset.")
                }
                var parameters: [(name: String, type: ModelType)] = []
                var labels: [String?] = []
                for parameter in function.signature.parameterClause.parameters {
                    labels.append(parameter.firstName.text == "_" ? nil : parameter.firstName.text)
                    parameters.append(((parameter.secondName ?? parameter.firstName).text, try types.read(parameter.type)))
                }
                signatures[helpers.count] = parameters
                try declare(function.name.text, labels, parameters, try types.read(result), body.statements, function.name, function.attributes)
            } catch { refusals.append(error) }
        }
        for (index, body, node, tla) in pending {
            do throws(Refusal) {
                let declared = scope.helpers[index]
                scope.parameters = signatures[index] ?? []
                let read = try HelperReader(expressions: expressions).value(of: body, &scope, giving: declared.result, at: node)
                let parameters = scope.parameters.map { Model.Helper.Parameter(name: Name($0.name), type: $0.type) }
                helpers[index] = .init(name: Name(declared.name, tla: tla), parameters: parameters, value: read, span: expressions.span(node))
            } catch { refusals.append(error) }
        }

        // A helper that reaches itself has no TLA+ definition of this plain form.
        for (index, _, node, _) in pending {
            var seen: Set<Int> = []
            var reached = helpers[index].map { Array($0.value.calledHelpers) } ?? []
            while let next = reached.popLast() {
                if next == index {
                    let name = scope.helpers[index].name
                    refusals.append(
                        expressions.refuse(node, "`\(name)` calls itself, directly or through another helper; that is not in the subset yet."))
                    break
                }
                if seen.insert(next).inserted, let other = helpers[next] { reached += other.value.calledHelpers }
            }
        }

        // `init`: each parameter is a setting of the same name, handed over unchanged; every
        // other line gives a state property its starting value.
        if initializers.count > 1 { refusals.append(expressions.refuse(initializers[1], "A model has one `init` in the subset.")) }
        if let initializer = initializers.first {
            do throws(Refusal) {
                scope.parameters = []
                for parameter in initializer.signature.parameterClause.parameters {
                    let name = (parameter.secondName ?? parameter.firstName).text
                    let type = try types.read(parameter.type)
                    guard parameter.secondName == nil, scope.settings.contains(where: { $0.name == name && $0.type == type }) else {
                        throw expressions.refuse(parameter, "A parameter of `init` is a `let \(name)` of the model, with the same name and type.")
                    }
                }
                for item in initializer.body?.statements ?? [] {
                    guard let assignment = item.item.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self) else {
                        throw expressions.refuse(item, "A line of `init` is `property = value` in the subset.")
                    }
                    var target = assignment.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text
                    if let access = assignment.leftOperand.as(MemberAccessExprSyntax.self),
                        access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
                        target = access.declName.baseName.text
                    }
                    guard let target else {
                        throw expressions.refuse(assignment.leftOperand, "A line of `init` is `property = value` in the subset.")
                    }
                    if scope.settings.contains(where: { $0.name == target }) {
                        guard assignment.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == target else {
                            throw expressions.refuse(assignment.rightOperand, "`\(target)` takes the parameter of the same name, unchanged.")
                        }
                        continue
                    }
                    guard let (id, type) = scope.field(target), slots[id.index].start == nil else {
                        throw expressions.refuse(assignment.leftOperand, "`\(target)` is not a state property that still needs its starting value.")
                    }
                    if let macro = assignment.rightOperand.as(MacroExpansionExprSyntax.self), macro.macroName.text == Vocabulary.anyOf {
                        guard macro.arguments.count == 1, let only = macro.arguments.first else {
                            throw expressions.refuse(macro, "Write `#anyOf(collection)`.")
                        }
                        var choices = try expressions.read(only.expression, &scope, expecting: .set(type))
                        if case .array = choices.type {
                            do { choices = try Expr.apply(.arrayElements, [choices], at: choices.span) } catch {
                                throw expressions.refuse(only, error.description)
                            }
                        }
                        guard choices.type == .set(type) else {
                            throw expressions.refuse(only, "`\(target)` is \(type), not a member of \(choices.type).")
                        }
                        slots[id.index].start = .anyOf(choices)
                    } else {
                        let read = try expressions.read(assignment.rightOperand, &scope, expecting: type)
                        guard read.type == type else {
                            throw expressions.refuse(assignment.rightOperand, "`\(target)` is \(type), not \(read.type).")
                        }
                        slots[id.index].start = .value(read)
                    }
                }
            } catch { refusals.append(error) }
        }
        for slot in slots {
            guard let start = slot.start else {
                refusals.append(expressions.refuse(slot.node, "Give the property its starting value here or in `init`."))
                continue
            }
            fields.append(.init(name: slot.name, type: slot.type, start: start, span: slot.at))
        }

        var reset: [Stmt] = []
        if let argument = declaration.attributes.attribute(Vocabulary.model)?.argumentList?.first(where: { $0.label?.text == "outputs" }) {
            guard let access = argument.expression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "self",
                let name = access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text,
                let family = enums.first(where: { $0.name.text == name && $0.attributes.has(Vocabulary.outputs) }) else {
                refusals.append(expressions.refuse(argument, "Name an @Outputs enum with outputs: Output.self."))
                return nil
            }
            guard let resolved = expressions.enums[name] else {
                refusals.append(problems[family.id] ?? expressions.refuse(argument, "Check the output declaration."))
                return nil
            }
            let at = expressions.span(argument)
            do {
                let empty = try Expr.arrayLiteral([], of: .enumeration(resolved.type), at: at)
                var name = "requestedEffects"
                while slots.contains(where: { ($0.name.tla ?? $0.name.swift) == name }) { name += "_" }
                reset = [.assign(FieldID(fields.count), empty, at)]
                fields.append(.init(name: Name("$effects", tla: name), type: empty.type, start: .value(empty), span: at))
                scope.declare(field: "$effects", empty.type)
            } catch {
                refusals.append(expressions.refuse(argument, error.description))
            }
        }

        for variable in others {
            do throws(Refusal) {
                let known = [Vocabulary.invariant, Vocabulary.constraint, Vocabulary.assumption, Vocabulary.temporal]
                let marks = known.filter { variable.attributes.has($0) }
                guard marks.count == 1, let mark = marks.first, variable.attributes.unknown(besides: [mark, Vocabulary.rename]).isEmpty else {
                    let other = variable.attributes.unknown(besides: marks + [Vocabulary.rename]).first?.attributeName.trimmedDescription
                    let named = other ?? marks.joined(separator: " @")
                    throw expressions.refuse(variable, "`@\(named)` on a computed property is not accepted by the new reader yet.")
                }
                guard let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                    case .getter(let body)? = binding.accessorBlock?.accessors
                else { throw expressions.refuse(variable, "A claim is one expression: `@Invariant var name: Bool { condition }`.") }
                let label = Name(name, tla: try rename(variable.attributes, expressions))
                scope.parameters = []
                if mark == Vocabulary.temporal {
                    temporals.append(.init(name: label, parameters: [], shape: try shape(body, variable), span: expressions.span(variable)))
                    continue
                }
                guard body.count == 1, let only = body.first?.item.as(ExprSyntax.self) else {
                    throw expressions.refuse(variable, "A claim is one expression: `@Invariant var name: Bool { condition }`.")
                }
                var claim = expressions
                claim.readsArrival = true
                let condition = try claim.read(only, &scope, expecting: .bool)
                guard condition.type == .bool else { throw expressions.refuse(only, "A claim is a Bool, not \(condition.type).") }
                let roles: [String: Model.Claim.Role] = [
                    Vocabulary.invariant: .invariant, Vocabulary.constraint: .constraint, Vocabulary.assumption: .assumption
                ]
                guard let role = roles[mark] else { continue }
                // An assumption is about the constants and settings: it is asked once, before any state.
                if role == .assumption {
                    var reads = condition.readFields
                    var waiting = Array(condition.calledHelpers), seen: Set<Int> = []
                    while let next = waiting.popLast() {
                        guard seen.insert(next).inserted, helpers.indices.contains(next), let helper = helpers[next] else { continue }
                        reads.formUnion(helper.value.readFields)
                        waiting += helper.value.calledHelpers
                    }
                    guard reads.isEmpty else {
                        throw expressions.refuse(only, "An `@Assumption` reads constants and settings only; a claim about state is an `@Invariant`.")
                    }
                }
                claims.append(.init(name: label, role: role, condition: condition, span: expressions.span(variable)))
            } catch { refusals.append(error) }
        }
        for function in temporalFunctions {
            do throws(Refusal) {
                guard let body = function.body, function.attributes.unknown(besides: [Vocabulary.temporal, Vocabulary.rename]).isEmpty else {
                    throw expressions.refuse(
                        function.name, "A temporal claim with values is `@Temporal func name(@In(values) x: T) -> TemporalProperty`.")
                }
                let parameters = try domains(function.signature.parameterClause.parameters)
                let label = Name(function.name.text, tla: try rename(function.attributes, expressions))
                temporals.append(
                    .init(name: label, parameters: parameters, shape: try shape(body.statements, function.name), span: expressions.span(function)))
            } catch { refusals.append(error) }
        }

        // Owned members whose outputs answer each other without end, refused by the checker's own rule before any
        // body is carried, at the `@Outputs` case where the loop starts.
        let locations = SourceLocationConverter(fileName: file, tree: declaration.root)
        var sites: [Int: Syntax] = [:]
        let ownedHeld = holding.owned.values.filter { $0.queues == nil }
        let reading = OutputGraphReader.read(
            declaration, owned: Dictionary(uniqueKeysWithValues: ownedHeld.map { ($0.name, $0.member.model.name.swift) }),
            handlers: holding.handlers.sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
            isAction: { $0.attributes.has(Vocabulary.action) }
        ) { site in
            let line = locations.location(for: site.positionAfterSkippingLeadingTrivia).line
            sites[line] = site
            return (file, line)
        }
        var memberGraphs: [String: @Sendable () -> OwnedOutputGraph] = [:]
        for held in ownedHeld {
            let graph = held.member.outputGraph
            memberGraphs[held.name] = { graph }
        }
        let outputGraph = reading.graph(members: memberGraphs)
        do {
            try outputGraph.refuseLoops()
        } catch {
            refusals.append(expressions.refuse(sites[error.line] ?? Syntax(declaration.name), error.message))
            return nil
        }

        statements.holding = holding
        statements.helpers = HelperFacts.of(helpers)
        for function in steps {
            do throws(Refusal) {
                guard function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) }), let body = function.body else {
                    throw expressions.refuse(function.name, "An action is a `mutating func` with a body.")
                }
                guard function.signature.returnClause == nil, function.signature.effectSpecifiers?.asyncSpecifier == nil else {
                    throw expressions.refuse(function.signature, "An action returns nothing and is not `async`.")
                }
                let parameters = try domains(function.signature.parameterClause.parameters)
                var fairness = Model.Fairness.none
                if let mark = function.attributes.attribute(Vocabulary.fair) {
                    fairness = mark.argumentList?.first?.expression.trimmedDescription == ".strong" ? .strong : .weak
                }
                let read = try statements.read(body.statements, &scope, action: true)
                if let late = StmtReader.lateWhen(in: read) { throw late }
                actions.append(
                    .init(name: Name(function.name.text, tla: try rename(function.attributes, expressions)), parameters: parameters,
                        fairness: fairness, body: reset + read, span: expressions.span(function)))
            } catch { refusals.append(error) }
        }

        // Each linked member: a step in which it takes the next message from its inbox, and a
        // step in which this model's `@Outputs(of:)` method takes the next output it said. A member
        // that holds linked members of its own brings its steps that move their messages. Each of
        // these steps is also its queue's take, before the room check: `NoUnacceptedMessage`
        // asks that it be possible whenever the queue holds a message. A member's takes line up
        // with its steps after the authored ones.
        let authored = actions.count
        var takes: [Model.Take] = []
        for held in holding.owned.values.sorted(by: { $0.field.index < $1.field.index }) {
            do throws(Refusal) {
                let carried = held.member.model.actions.dropFirst(held.member.authored)
                for (action, take) in zip(carried, held.member.model.takes) {
                    let name = held.queues == nil ? held.name : String(held.name.dropFirst())
                    let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                        try statements.carry(action, of: held, arguments: nil, &inner)
                    }
                    actions.append(.init(name: Name("\(name).\(action.name.swift)", tla: "\(name)_\(action.name.tla ?? action.name.swift)"),
                        parameters: action.parameters, fairness: action.fairness, body: body, span: action.span))
                    guard let position = held.member.positions[take.field.index] else {
                        throw Refusal(message: "A member's queue is not in its state.", span: take.span)
                    }
                    takes.append(.init(name: Name("\(name).\(take.name.swift)", tla: "\(name)_\(take.name.tla ?? take.name.swift)"),
                        field: held.field, path: [position] + take.path, address: take.address, body: body, span: take.span))
                }
            } catch { refusals.append(error) }
            guard let queues = held.queues else { continue }
            do throws(Refusal) {
                var steps = [(queues.inbox, try receive(held, queues))]
                if let outbox = queues.outbox { steps.append((outbox, try answer(held, outbox))) }
                for (queue, step) in steps {
                    let action: Model.Action
                    if let copies = held.copies {
                        let at = step.span
                        let id = Expr.parameter(ParameterID(0), copies.type, at: at)
                        let present = try built(at) { () throws(Expr.Malformed) -> Expr in
                            let keys = try Expr.apply(.dictKeys, [.field(held.field, held.fieldType, at: at)], at: at)
                            return try .apply(.setContains, [keys, id], at: at)
                        }
                        let parameter = Model.Parameter(name: Name("copyID"), type: copies.type, domain: .wholeType, span: at)
                        action = .init(name: step.name, parameters: [parameter], fairness: .weakEach,
                            body: [.when(present, at), .local(copies.key, id, at)] + step.body, span: at)
                    } else { action = step }
                    actions.append(action)
                    let field = fields[queue.index].name
                    takes.append(.init(name: Name(field.swift + ".takes", tla: (field.tla ?? field.swift) + "_takes"),
                        field: queue, path: [], address: action.parameters.first, body: action.body, span: action.span))
                }
            } catch { refusals.append(error) }
        }
        func receive(_ held: Held, _ queues: Held.Queues) throws(Refusal) -> Model.Action {
            let at = fields[held.field.index].span
            let name = String(held.name.dropFirst())
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                let (message, taken) = try next(queues.inbox, of: held, called: "message", at: at, &inner)
                var result: [Stmt] = []
                for (index, action) in held.member.model.actions.prefix(held.member.authored).enumerated().reversed() {
                    var arguments: [LocalID] = []
                    var bound: [Stmt] = []
                    for (position, parameter) in action.parameters.enumerated() {
                        let id = inner.bind(parameter.name.swift, parameter.type, at: at)
                        bound.append(.local(id, try built(at) { () throws(Expr.Malformed) in
                            try .caseField(message, index, position, at: at)
                        }, at))
                        arguments.append(id)
                    }
                    let carried = bound + (try statements.carry(action, of: held, arguments: arguments, &inner))
                    if result.isEmpty {
                        result = carried
                    } else {
                        let test = try built(at) { () throws(Expr.Malformed) in try Expr.isCase(message, index, at: at) }
                        result = [.branch(test, then: carried, else: result, at)]
                    }
                }
                return taken + result
            }
            return .init(name: Name("\(held.name).receive", tla: "\(name)_receive"), parameters: [], fairness: .weak, body: body, span: at)
        }
        func answer(_ held: Held, _ outbox: FieldID) throws(Refusal) -> Model.Action {
            let at = fields[outbox.index].span
            guard let method = holding.handlers[held.name] else {
                throw Refusal(message: "`\(held.name)` has outputs: take them in an `@Outputs(of: \\Self.\(held.name))` method.", span: at)
            }
            let parameters = method.signature.parameterClause.parameters
            guard let parameter = parameters.first, parameters.count == (held.copies == nil ? 1 : 2), let code = method.body else {
                throw expressions.refuse(method.signature, held.copies == nil
                    ? "An `@Outputs(of:)` method takes the output as its one parameter."
                    : "A handler for linked copies takes an output and `from id: MemberID<Model>`.")
            }
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                let (_, taken) = try next(outbox, of: held, called: (parameter.secondName ?? parameter.firstName).text, at: at, &inner)
                var bound = taken
                if let copies = held.copies, let speaker = parameters.last {
                    guard speaker.firstName.text == "from", try types.read(speaker.type) == copies.type else {
                        throw expressions.refuse(speaker, "Name the sender with `from id: \(copies.type)`.")
                    }
                    let key = inner.bind((speaker.secondName ?? speaker.firstName).text, copies.type, at: expressions.span(speaker))
                    bound.append(.local(key, .local(copies.key, copies.type, at: at), at))
                }
                return bound + (try statements.read(code.statements, &inner))
            }
            // The step that takes the member's next output, written in TLA+ under the method's name.
            let name = Name("\(held.name).outputs", tla: try rename(method.attributes, expressions) ?? method.name.text)
            return .init(name: name, parameters: [], fairness: .weak, body: body, span: expressions.span(method))
        }
        /// The front of a queue, bound to `called`, and the queue without it.
        func next(_ queue: FieldID, of held: Held, called: String, at: SourceSpan, _ inner: inout Scope) throws(Refusal) -> (Expr, [Stmt]) {
            let stored = fields[queue.index].type
            let type: ModelType
            if case .dictionary(_, let value) = stored { type = value } else { type = stored }
            let list = try built(at) { () throws(Expr.Malformed) in try held.queue(queue, type: type, at: at) }
            guard case .array(let element) = list.type else { throw Refusal(message: "A queue is a list.", span: at) }
            let id = inner.bind(called, element, at: at)
            let statements = try built(at) { () throws(Expr.Malformed) -> [Stmt] in
                [.when(try .apply(.intGreater, [try .apply(.arrayCount, [list], at: at), .int(0, at: at)], at: at), at),
                 .local(id, try .apply(.arraySubscript, [list, .int(0, at: at)], at: at), at),
                 try held.writing(.apply(.arrayRemovingFirst, [list], at: at), to: queue, at: at)]
            }
            return (.local(id, element, at: at), statements)
        }
        func built<T>(_ at: SourceSpan, _ make: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
            do { return try make() } catch { throw Refusal(message: "The reader built a malformed queue step: \(error.description).", span: at) }
        }
        // A step that adds to a queue that already holds messages may not leave more than its
        // room: SystemScheduling's admission rule. A step that fills an empty queue past its room
        // is a step, and `NoQueueOverfill` reports it.
        // Every queue in this model's state, its own and its members', at any depth: the field it
        // is in, the path through records to it, and its room.
        var rooms: [(field: FieldID, path: [Int], room: Int)] = []
        for held in holding.owned.values.sorted(by: { $0.field.index < $1.field.index }) {
            if let queues = held.queues {
                rooms += [queues.inbox, queues.outbox].compactMap { $0 }.map { ($0, [], queues.capacity) }
            }
            rooms += held.member.queues.map { (held.field, $0.path, $0.room) }
        }
        var admitted = actions
        if !rooms.isEmpty {
            do throws(Refusal) {
                let at = expressions.span(declaration.name)
                func queue(_ field: FieldID, _ path: [Int]) throws(Refusal) -> Expr {
                    var value = Expr.field(field, fields[field.index].type, at: at)
                    for position in path {
                        let inner = value
                        value = try built(at) { () throws(Expr.Malformed) -> Expr in try .recordField(inner, position, at: at) }
                    }
                    return value
                }
                // Only ids still present can have waiting messages. A newly inserted id had no messages.
                func checkRoom(_ list: Expr, previous: Expr?, capacity: Int) throws(Refusal) -> Expr {
                    func check(_ list: Expr, _ old: Expr?) throws(Expr.Malformed) -> Expr {
                        let now = try Expr.apply(.arrayCount, [list], at: at)
                        let fits = try Expr.apply(.intLessOrEqual, [now, .int(capacity, at: at)], at: at)
                        guard let old else { return fits }
                        let was = try Expr.apply(.arrayCount, [old], at: at)
                        return try .apply(.or, [try .apply(.equal, [was, .int(0, at: at)], at: at),
                            try .apply(.or, [try .apply(.intLessOrEqual, [now, was], at: at), fits], at: at)], at: at)
                    }
                    guard case .dictionary(let key, .array(let message)) = list.type else {
                        return try built(at) { () throws(Expr.Malformed) in try check(list, previous) }
                    }
                    let id = scope.block { $0.bind("recipient", key, at: at) }
                    return try built(at) { () throws(Expr.Malformed) -> Expr in
                        let address = Expr.local(id, key, at: at)
                        let keys = try Expr.apply(.dictKeys, [list], at: at)
                        let old: Expr?
                        if let previous {
                            old = try .apply(.dictValueOrDefault, [previous, address, .arrayLiteral([], of: message, at: at)], at: at)
                        } else { old = nil }
                        let condition = try check(.apply(.dictValue, [list, address], at: at), old)
                        return try .quantified(.allSatisfy, id, over: keys, body: condition, at: at)
                    }
                }
                admitted = try actions.map { (action: Model.Action) throws(Refusal) -> Model.Action in
                    let changed = Stmt.assigned(in: action.body)
                    var before: [Stmt] = []
                    var checks: [Stmt] = []
                    for (field, path, room) in rooms where changed.contains(field) {
                        let list = try queue(field, path)
                        let id = scope.bind("\(fields[field.index].name.tla ?? fields[field.index].name.swift)_before", list.type, at: at)
                        before.append(.local(id, list, at))
                        let previous = Expr.local(id, list.type, at: at)
                        checks.append(.when(try checkRoom(list, previous: previous, capacity: room), at))
                    }
                    return .init(name: action.name, parameters: action.parameters, fairness: action.fairness,
                        body: before + action.body + checks, span: action.span)
                }
                // The members' queues are held by their own carried claims.
                var within: [Expr] = []
                for (field, path, room) in rooms where path.isEmpty {
                    let list = try queue(field, path)
                    within.append(try checkRoom(list, previous: nil, capacity: room))
                }
                if var all = within.first {
                    for next in within.dropFirst() {
                        let sum = all
                        all = try built(at) { () throws(Expr.Malformed) -> Expr in try .apply(.and, [sum, next], at: at) }
                    }
                    claims.append(.init(name: Name("NoQueueOverfill"), role: .invariant, condition: all, span: at))
                }
            } catch { refusals.append(error) }
        }

        guard refusals.isEmpty else { return nil }
        do {
            let name = Name(declaration.name.text, tla: try rename(declaration.attributes, expressions))
            // One pool of ids for each model held in copies, sized by the bound given for its property; and the pools of
            // the members, whose ids the holder's state holds too.
            var pools: [Model.Pool] = []
            for declared in owned {
                var needed = declared.member.model.pools
                if declared.copies {
                    let role = declared.queues == nil ? declared.name : String(declared.name.dropFirst())
                    needed.append(.init(model: declared.member.model.name.swift, size: copies[role]))
                }
                for pool in needed {
                    if let other = pools.first(where: { $0.model == pool.model }) {
                        guard other.size == pool.size else {
                            throw Refusal(message: "Two properties hold copies of `\(pool.model)`; give them the same bound.",
                                span: expressions.span(declared.node))
                        }
                    } else { pools.append(pool) }
                }
            }
            // Checked on its own, a model admits each step over every queue in its state. Held by
            // another model, its steps are the holder's, which admits them over the whole step.
            func made(_ actions: [Model.Action]) throws -> Model {
                try Model(name: name, span: expressions.span(declaration), constants: constants, fields: fields, locals: scope.locals,
                    helpers: helpers.compactMap { $0 }, actions: actions, claims: claims, temporals: temporals, settings: settings,
                    takes: takes, pools: pools)
            }
            let model = try made(admitted)
            var member = Member(try made(actions), authored: authored, outputGraph: outputGraph)
            member.queues = rooms.compactMap { room in
                guard let position = member.positions[room.field.index] else { return nil }
                return ([position] + room.path, room.room)
            }
            // A model that holds members keeps no outputs in its state: what it says leaves it.
            guard !owned.isEmpty, let outputs = member.outputs else { return Read(model: model, member: member) }
            if let claim = claims.first(where: { $0.condition.readFields.contains(outputs.index) }) {
                throw Refusal(message: "A model with members keeps no outputs in its state, so a claim cannot read them.", span: claim.span)
            }
            return Read(model: try model.withoutField(outputs), member: member)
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
