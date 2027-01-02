// A model as text, for golden files and for reading what the gate produced, in the way
// `swiftc -dump-ast` shows a compiler's tree. Names appear as the author wrote them.

extension Model {
    public var dump: String {
        var lines = ["model \(name.swift)"]
        for setting in settings {
            let domain = setting.domain.map { " in \(text($0, []))" } ?? ""
            lines.append("setting \(setting.name.swift): \(setting.type)" + domain + (setting.value.map { " = \(text($0, []))" } ?? ""))
        }
        for constant in constants {
            lines.append("constant \(constant.name.swift): \(constant.type) = \(text(constant.value, []))")
        }
        for field in fields {
            switch field.start {
            case .value(let value): lines.append("field \(field.name.swift): \(field.type) = \(text(value, []))")
            case .anyOf(let choices): lines.append("field \(field.name.swift): \(field.type) = anyOf \(text(choices, []))")
            }
        }
        for helper in helpers {
            let parameters = helper.parameters.map { "\($0.name.swift): \($0.type)" }.joined(separator: ", ")
            let value = text(helper.value, helper.parameters.map(\.name))
            lines.append("helper \(helper.name.swift)(\(parameters)): \(helper.value.type) = \(value)")
        }
        func append(_ action: Action, kind: String) {
            let parameters = action.parameters.enumerated().map { index, parameter in
                switch parameter.domain {
                case .wholeType: "\(parameter.name.swift): \(parameter.type)"
                case .sentByHolder: "\(parameter.name.swift): \(parameter.type) sent by holder"
                case .members(let members):
                    "\(parameter.name.swift): \(parameter.type) in \(text(members, action.parameters.prefix(index).map(\.name)))"
                }
            }
            let fairness = action.fairness == .none ? "" : " fair(\(action.fairness.rawValue))"
            lines.append("\(kind) \(action.name.swift)(\(parameters.joined(separator: ", ")))\(fairness)")
            lines += text(action.body, action.parameters.map(\.name), indent: 1)
            if let result = action.result { lines.append("  return " + text(result, action.parameters.map(\.name))) }
        }
        for offer in memberOffers { append(offer, kind: "memberOffer") }
        for action in actions { append(action, kind: "action") }
        for process in processes {
            let family = [process.copy, process.family].compactMap { $0 }.map { "\($0.name.swift): \($0.type)" }.joined(separator: ", ")
            let steps = process.steps.map { actions[$0].name.swift }.joined(separator: ", ")
            let path = process.path.isEmpty ? "" : String(describing: process.path)
            lines.append("process \(process.name.swift)(\(family)) at \(fields[process.position.index].name.swift)\(path): \(steps)")
        }
        for take in takes {
            lines.append("take \(take.name.swift) from \(fields[take.field.index].name.swift)\(take.path)")
            lines += text(take.body, take.address.map { [$0.name] } ?? [], indent: 1)
        }
        for claim in claims {
            let next = claim.role.readsMove ? fields.map { Name("next." + $0.name.swift) } : []
            lines.append("\(claim.role.rawValue) \(claim.name.swift) = \(text(claim.condition, next))")
        }
        for refinement in refinements {
            let parts = zip(refinement.target.settings.map(\.name) + refinement.target.fields.map(\.name), refinement.settings + refinement.fields)
                .map { "\($0.swift): \(text($1, []))" }
            lines.append("refinement \(refinement.name.swift) = \(refinement.target.name.swift)(\(parts.joined(separator: ", ")))")
        }
        for temporal in temporals {
            let names = temporal.parameters.map(\.name)
            func describe(_ shape: Temporal.Shape) -> String {
                switch shape {
                case .all(let children): "all([\(children.map(describe).joined(separator: ", "))])"
                case .always(let one): "always(\(text(one, names)))"
                case .eventually(let one): "eventually(\(text(one, names)))"
                case .alwaysEventually(let one): "alwaysEventually(\(text(one, names)))"
                case .eventuallyAlways(let one): "eventuallyAlways(\(text(one, names)))"
                case .leadsTo(let from, let to): "leadsTo(\(text(from, names)), \(text(to, names)))"
                case .eventuallyIfEver(let trigger, let target): "eventuallyIfEver(\(text(trigger, names)), \(text(target, names)))"
                case .conditional(let condition, let yes, let no):
                    "conditional(\(text(condition, names)), then: \(describe(yes)), else: \(describe(no)))"
                case .alwaysStep(let selected, let before, let after, let predicate):
                    "alwaysStep(on: \(text(selected, names))) { \(locals[before.index].name.swift), \(locals[after.index].name.swift) in "
                        + "\(text(predicate, names)) }"
                }
            }
            let shape = describe(temporal.shape)
            lines.append("temporal \(temporal.name.swift)(\(names.map(\.swift).joined(separator: ", "))) = \(shape)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// One action without unrelated model declarations or source locations.
    package func dump(of action: Action) -> [String] {
        let names = action.parameters.map(\.name)
        return text(action.body, names, indent: 0) + (action.result.map { ["return " + text($0, names)] } ?? [])
    }

    private func text(_ body: [Stmt], _ parameters: [Name], indent: Int) -> [String] {
        let pad = String(repeating: "  ", count: indent)
        return body.flatMap { statement -> [String] in
            switch statement {
            case .when(let condition, _):
                return ["\(pad)when \(text(condition, parameters))"]
            case .assertion(let condition, _):
                return ["\(pad)assert \(text(condition, parameters))"]
            case .assign(let id, let value, _):
                return ["\(pad)assign \(fields[id.index].name.swift) = \(text(value, parameters))"]
            case .send(let requirement, let message, _):
                return ["\(pad)send \(requirement) \(text(message, parameters))"]
            case .pick(let id, let values, _):
                return ["\(pad)let \(locals[id.index].name.swift) = oneOf \(text(values, parameters))"]
            case .request(let id?, let values?, _):
                return ["\(pad)let \(locals[id.index].name.swift) = request \(text(values, parameters))"]
            case .request:
                return ["\(pad)request"]
            case .local(let id, let value, _):
                return ["\(pad)let \(locals[id.index].name.swift) = \(text(value, parameters))"]
            case .branch(let condition, let yes, let no, _):
                var lines = ["\(pad)if \(text(condition, parameters))"] + text(yes, parameters, indent: indent + 1)
                if !no.isEmpty { lines += ["\(pad)else"] + text(no, parameters, indent: indent + 1) }
                return lines
            case .untranslated(let rest):
                // The Swift's own text is part of the model: changing it changes the model.
                let writes = rest.writes.sorted().map { fields[$0].name.swift }.joined(separator: ", ")
                return ["\(pad)untranslated writes [\(writes)]"] + rest.source.split(separator: "\n").map { "\(pad)  | \($0)" }
            }
        }
    }

    private func pair(_ key: Expr, _ value: Expr, _ parameters: [Name]) -> String {
        "\(text(key, parameters)): \(text(value, parameters))"
    }

    private func text(_ expression: Expr, _ parameters: [Name]) -> String {
        switch expression.kind {
        case .bool(let value): "\(value)"
        case .int(let value): "\(value)"
        case .string(let value): "\"\(value)\""
        case .keyValue(let value): "\(value)"
        case .none: "nil"
        case .enumCase(let index, let values):
            if case .enumeration(let declared) = expression.type {
                "\(declared.name).\(declared.cases[index].name)"
                    + (values.isEmpty ? "" : "(" + values.map { text($0, parameters) }.joined(separator: ", ") + ")")
            } else { "?" }
        case .allCases:
            if case .array(.enumeration(let declared)) = expression.type { "\(declared.name).allCases" } else { "?" }
        case .setLiteral(let elements): "set[\(elements.map { text($0, parameters) }.joined(separator: ", "))]"
        case .arrayLiteral(let elements): "array[\(elements.map { text($0, parameters) }.joined(separator: ", "))]"
        case .dictionaryLiteral(let parts):
            "dictionary[\(stride(from: 0, to: parts.count, by: 2).map { pair(parts[$0], parts[$0 + 1], parameters) }.joined(separator: ", "))]"
        case .mapped(let variable, let collection, let body):
            "map(\(locals[variable.index].name.swift) in \(text(collection, parameters)), \(text(body, parameters)))"
        case .dictionaryFrom(let variable, let keys, let value):
            "dictionary(\(locals[variable.index].name.swift) in \(text(keys, parameters)), \(text(value, parameters)))"
        case .record(let values):
            if case .record(let declared) = expression.type {
                "\(declared.name)(\(zip(declared.fields, values).map { "\($0.name): \(text($1, parameters))" }.joined(separator: ", ")))"
            } else { "?" }
        case .isCase(let base, let index): "isCase(\(text(base, parameters)), \(index))"
        case .caseField(let base, let index, let field): "caseField(\(text(base, parameters)), \(index), \(field))"
        case .recordField(let base, let index):
            if case .record(let declared) = base.type { "\(text(base, parameters)).\(declared.fields[index].name)" } else { "?" }
        case .recordWith(let base, let index, let value):
            if case .record(let declared) = base.type {
                "with(\(text(base, parameters)), \(declared.fields[index].name): \(text(value, parameters)))"
            } else { "?" }
        case .field(let id): fields[id.index].name.swift
        case .constant(let id): constants[id.index].name.swift
        case .setting(let id): settings[id.index].name.swift
        case .parameter(let id): parameters[id.index].swift
        case .local(let id): locals[id.index].name.swift
        case .enabled(let id, let arguments):
            "isEnabled(\(actions[id.index].name.swift)(\(arguments.map { text($0, parameters) }.joined(separator: ", "))))"
        case .memberEnabled(let id, let arguments):
            "memberEnabled(\(memberOffers[id.index].name.swift)(\(arguments.map { text($0, parameters) }.joined(separator: ", "))))"
        case .call(let id, let arguments):
            "\(helpers[id.index].name.swift)(\(arguments.map { text($0, parameters) }.joined(separator: ", ")))"
        case .apply(let op, let operands):
            "\(op.rawValue)(\(operands.map { text($0, parameters) }.joined(separator: ", ")))"
        case .conditional(let condition, let yes, let no):
            "conditional(\(text(condition, parameters)), \(text(yes, parameters)), \(text(no, parameters)))"
        case .binding(let variable, let value, let body):
            "let(\(locals[variable.index].name.swift) = \(text(value, parameters)), \(text(body, parameters)))"
        case .quantified(let quantifier, let variable, let collection, let body):
            "\(quantifier.rawValue)(\(locals[variable.index].name.swift) in \(text(collection, parameters)), \(text(body, parameters)))"
        }
    }
}
