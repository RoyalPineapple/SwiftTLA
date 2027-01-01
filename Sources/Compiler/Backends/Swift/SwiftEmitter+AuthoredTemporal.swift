import SwiftTLA
import struct SwiftTLACheckedModel.Name

extension SwiftEmitter {
    /// The compiler supplies the checked nesting and scope of each predicate.
    /// The author supplies the values in one Swift getter, including its enabledness context.
    mutating func authoredTemporalProperty(
        _ property: CompiledTemporal<CompiledStateQuery>, configurationParameters: String, arguments: String
    ) throws -> (declaration: String, check: String) {
        // The reader keys the claim by its declared name; the compiled name may carry a suffix that avoids a TLA+ name.
        let declared = program.layout.properties.first { $0.id == property.id }?.declaration.name
        guard let authored = model.surface.authoredStruct,
              let name = declared.flatMap({ authored.claimSwiftNames[$0] }) ?? authored.claimSwiftNames[property.name] else {
            throw unsupported("a temporal claim that is no property of the author's struct")
        }
        let function = "_temporal\(property.id.ordinal)"
        let propertyCase = try propertyCase(named: declared ?? property.name)
        let bound = property.bindings.map { binder($0.binder) }
        let inputs: String?
        if let labels = declared.flatMap({ authored.temporalLabels[$0] }) ?? authored.temporalLabels[property.name] {
            guard labels.count == bound.count else { throw unsupported("a temporal method whose parameters are not its domains") }
            inputs = zip(labels, bound).map { label, value in label.map { "\($0): \(value)" } ?? value }
                .joined(separator: ", ")
        } else {
            inputs = nil
        }
        // The values of each parameter: the author's own `@In` expression, evaluated on the state that binds the claim.
        let domains = declared.flatMap({ authored.temporalDomains[$0] }) ?? authored.temporalDomains[property.name]
        if let domains, domains.count != property.bindings.count {
            throw unsupported("a temporal claim whose parameters are not its domains")
        }
        // Each bound parameter's checked type.
        let parameters = checked.temporals.first { $0.name.unescapedSwift == Name.unescaped(name) }?.parameters ?? []
        guard parameters.count == property.bindings.count else {
            throw unsupported("a temporal claim whose parameters are not its bindings")
        }
        var values: [String] = []
        for index in property.bindings.indices {
            if let function = domains?[index] {
                values.append("self.\(function)()")
            } else if let finite = everyValue(of: EmitterType(parameters[index].type, authored: nil)) {
                // A Bool or enum parameter written without `@In` ranges over every value of its type.
                values.append(finite)
            } else {
                throw unsupported("a temporal parameter with neither `@In` nor a finite type")
            }
        }
        var read = authored.reads.expression(name, on: "_model", query: "query", arguments: inputs)
        var needsQuery = authored.reads.contains(name)
        let readsTurn = property.expression.predicates.contains { predicate in
            model.insideTurnActions.contains { turn in predicate.enabledActions.contains { program[$0].declaration.name == turn.name } }
        }
        let readiness = readsTurn ? ", needsReadiness: true" : ""
        // A property marked with a temporal word is the formula's Bool leaf.
        if let mark = declared.flatMap({ authored.temporalMarks[$0] }) ?? authored.temporalMarks[property.name] {
            let source = mark.source.map { source in
                let getter = Name.unescaped(source)
                if authored.reads.contains(getter) { needsQuery = true }
                return authored.reads.expression(getter, on: "_model", query: "query") + ", "
            } ?? ""
            if mark.perId {
                guard let key = parameters.first, parameters.count == 1 else {
                    throw unsupported("a per-id temporal mark without one bound domain")
                }
                // Both forms compute all IDs at once. Only the fixed map
                // has a declared word. A changing domain also reports presence.
                let keyType = EmitterType.spelling(of: key.type)
                let resultType: String, word: String
                if case .eventuallyIfEver = property.expression {
                    resultType = "[\(keyType): \(nativeBoolType)]"
                    word = ""
                } else {
                    resultType = "SwiftTLA.TotalMap<\(keyType), \(nativeBoolType)>"
                    word = ", word: { .\(mark.word)($0) }"
                }
                let domain = values[0]
                let bind = needsQuery ? "let query = SwiftTLA._AuthoredCursor.checkingTurns(on: state, reading: query)\n" : ""
                let captures = machineCaptures.isEmpty ? "" : "[\(machineCaptures.joined(separator: ", "))] "
                let declaration = """
                private static func \(function)(in state: Self\(configurationParameters),
                    reading query: SwiftTLA._AuthoredCursor.Query) throws -> \(resultType) {
                    \(bind)\(authoredModelRead(read))
                }
                """
                let check = """
                if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) {
                    result[.\(propertyCase)] = SwiftTLA._TemporalPredicate<Self>.keyed(
                        ids: \(domain)\(readiness)\(word)
                    ) { \(captures)state, query in
                        try Self.\(function)(in: state\(arguments), reading: query)
                    }
                }
                """
                return (declaration, check)
            } else {
                read = "SwiftTLA.TemporalCondition.\(mark.word)(\(source)\(read))"
            }
        }
        // An `@Invariant` that reads `previous` is asked on each move, in the state after it, with the state before it
        // lent as `previous`.
        let moves = [declared, property.name].contains { $0.map(authored.moveClaims.contains) == true }
        let body = authoredModelRead(read)
        let observation: String
        let move = declared.flatMap({ authored.temporalMoves[$0] }) ?? authored.temporalMoves[property.name]
        if moves {
            observation = """
            return .always(try SwiftTLA._authoredMove(from: state, to: nextState, load: { $0 }) {
                $1._swiftTLAPrevious_\(name)($0, reading: query)
            })
            """
        } else if let move {
            let inputs = (["nextState"] + bound + ["reading: query"]).joined(separator: ", ")
            let step = authoredModelRead("_model.\(move)(\(inputs))")
            observation = """
            if state == nextState {
                \(body)
            }
            \(step)
            """
        } else {
            observation = body
        }
        let boundParameters = zip(property.bindings, parameters).map { binding, parameter in
            ", \(binder(binding.binder)): \(EmitterType.spelling(of: parameter.type))"
        }.joined()
        let boundArguments = bound.map { ", \($0): \($0)" }.joined()
        let receiver = moves ? "nextState" : "state"
        let bind = needsQuery ? "let query = SwiftTLA._AuthoredCursor.checkingTurns(on: \(receiver), reading: query)\n" : ""
        let declaration = """
        private static func \(function)(in state: Self, nextState: Self\(configurationParameters)\(boundParameters),
            reading query: SwiftTLA._AuthoredCursor.Query) throws -> TemporalCondition<\(nativeBoolType)> {
            \(bind)\(observation)
        }
        """
        let captures = machineCaptures + bound
        let captureList = captures.isEmpty ? "" : "[\(captures.joined(separator: ", "))] "
        let shape = Self.temporalSource(property.expression.map { leaf in
            if moves { return ".move" }
            if case .stutteringStep = leaf.expression.computation.operation { return ".move" }
            return ".state"
        })
        let condition = "SwiftTLA._TemporalPredicate<Self>.bind(\(shape)\(readiness)) { \(captureList)state, nextState, query in "
            + "try Self.\(function)(in: state, nextState: nextState\(arguments)\(boundArguments), reading: query) }"
        guard !property.bindings.isEmpty else {
            return (declaration, "if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) { result[.\(propertyCase)] = (\(condition), nil) }")
        }
        let members = "_temporalMembers\(property.id.ordinal)"
        let loops = zip(property.bindings, values).map { binding, domain in
            "for \(binder(binding.binder)) in SwiftTLA._claimIds(\(domain)) {"
        }.joined(separator: "\n")
        let id = bound.count == 1 ? "SwiftTLA._reportValue(\(bound[0]))"
            : "[" + bound.map { "SwiftTLA._reportValue(\($0))" }.joined(separator: ", ") + "].joined(separator: \", \")"
        let labels = "_temporalLabels\(property.id.ordinal)"
        let check = """
        if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) {
        var \(members): [TemporalCondition<SwiftTLA._TemporalPredicate<Self>>] = []
        var \(labels): [\(nativeStringType)] = []
        \(loops)
        \(members).append(\(condition))
        \(labels).append(\(id))
        \(String(repeating: "}\n", count: property.bindings.count))
        result[.\(propertyCase)] = (.all(\(members)), \(labels))
        }
        """
        return (declaration, check)
    }

    /// The Swift source of a temporal formula whose leaves are already Swift source.
    static func temporalSource(_ value: TemporalCondition<String>) -> String {
        switch value {
        case .always(let predicate): ".always(\(predicate))"
        case .eventually(let predicate): ".eventually(\(predicate))"
        case .alwaysEventually(let predicate): ".alwaysEventually(\(predicate))"
        case .eventuallyAlways(let predicate): ".eventuallyAlways(\(predicate))"
        case .leadsTo(let source, let target): ".leadsTo(\(source), \(target))"
        case .eventuallyIfEver(let trigger, let target): ".eventuallyIfEver(\(trigger), \(target))"
        case .all(let conditions): ".all([\(conditions.map(temporalSource).joined(separator: ", "))])"
        case .conditional(let predicate, let yes, let no):
            ".conditional(\(predicate), then: \(temporalSource(yes)), else: \(temporalSource(no)))"
        }
    }
}
