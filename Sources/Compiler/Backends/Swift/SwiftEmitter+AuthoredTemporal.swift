import SwiftTLA

extension SwiftEmitter {
    /// The compiler supplies the checked nesting and scope of each predicate.
    /// The author supplies the values in one Swift getter, including its enabledness context.
    mutating func authoredTemporalProperty(
        _ property: CompiledTemporal<CompiledStateQuery>, configurationParameters: String, arguments: String
    ) throws -> (declaration: String, check: String, ids: String?) {
        // The reader keys the claim by its declared name; the compiled name may carry a suffix that avoids a TLA+ name.
        let declared = program.layout.properties.first { $0.id == property.id }?.declaration.name
        guard let authored = model.surface.authoredStruct,
              let name = declared.flatMap({ authored.claimSwiftNames[$0] }) ?? authored.claimSwiftNames[property.name] else {
            throw unsupported("a temporal claim that is no property of the author's struct")
        }
        let function = "_temporal\(property.id.ordinal)"
        let bound = property.bindings.map { binder($0.binder) }
        let boundParameters = try property.bindings.map {
            ", \(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))"
        }.joined()
        let boundArguments = bound.map { ", \($0): \($0)" }.joined()
        var read = "_model.`\(name)`"
        if let labels = declared.flatMap({ authored.temporalLabels[$0] }) ?? authored.temporalLabels[property.name] {
            guard labels.count == bound.count else { throw unsupported("a temporal method whose parameters are not its domains") }
            read += "(" + zip(labels, bound).map { label, value in label.map { "\($0): \(value)" } ?? value }
                .joined(separator: ", ") + ")"
        }
        // A property marked with a temporal word is the formula's Bool leaf.
        if let mark = declared.flatMap({ authored.temporalMarks[$0] }) ?? authored.temporalMarks[property.name] {
            let source = mark.source.map { "_model.`\($0)`, " } ?? ""
            // A claim per id reads the Bool of the one id the machine asks about.
            if mark.perId, let id = bound.first {
                if case .eventuallyIfEver = property.expression {
                    // An id that ever shows up as a key is later a key whose Bool is true.
                    read = "(\(read)[\(id)]).map { SwiftTLA.TemporalCondition.eventuallyIfEver(true, $0) } ?? .eventuallyIfEver(false, false)"
                } else {
                    read = "SwiftTLA.TemporalCondition.\(mark.word)(\(source)\(read)[\(id)])"
                }
            } else {
                read = "SwiftTLA.TemporalCondition.\(mark.word)(\(source)\(read))"
            }
        }
        let enabled = Set(property.expression.predicates.flatMap(\.enabledActions))
        // An `@Invariant` that reads `previous` is asked on each move, in the state after it, with the state before it
        // lent as `previous`.
        let moves = [declared, property.name].contains { $0.map(authored.moveClaims.contains) == true }
        let body = authoredModelRead(read, needsEnabledness: !enabled.isEmpty, configurationArguments: arguments)
        let observation: String
        let select = declared.flatMap({ authored.temporalSelections[$0] }) ?? authored.temporalSelections[property.name]
        if moves {
            observation = """
            .always(try SwiftTLA._authoredMove(from: state, to: nextState, load: { try Self._authoredModel($0\(arguments)) }) {
                $0.`\(name)`
            })
            """
        } else if let select {
            let values = "_next.\(select)(\(bound.joined(separator: ", ")))"
            observation = """
            if state == nextState {
                \(body)
            }
            let _next = try Self._authoredModel(nextState\(arguments))
            return \(enabled.isEmpty ? "" : "try ")SwiftTLA._withTemporalSelections(\(values)) {
                \(body)
            }
            """
        } else {
            observation = body
        }
        let declaration = """
        private static func \(function)(in state: Snapshot, nextState: Snapshot\(configurationParameters)\(boundParameters)) \
        throws -> TemporalCondition<\(nativeBoolType)> {
            \(observation)
        }
        """
        let captures = machineCaptures + bound
        let captureList = captures.isEmpty ? "" : "[\(captures.joined(separator: ", "))] "
        let shape = Self.temporalSource(property.expression.map { leaf in
            if moves { return ".move" }
            if case .stutteringStep = leaf.expression.computation.operation { return ".move" }
            return ".state"
        })
        let condition = "SwiftTLA._TemporalPredicate<Snapshot>.bind(\(shape)) { \(captureList)state, nextState in "
            + "try Self.\(function)(in: state, nextState: nextState\(arguments)\(boundArguments)) }"
        let propertyCase = propertyCases[property.id]!
        guard !property.bindings.isEmpty else {
            return (declaration, "if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) { result[.\(propertyCase)] = \(condition) }", nil)
        }
        let members = "_temporalMembers\(property.id.ordinal)"
        let loops = try property.bindings.map { binding in
            "for \(binder(binding.binder)) in SwiftTLA._claimIds(\(try actionDomain(binding, state: ""))) {"
        }.joined(separator: "\n")
        let check = """
        if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) {
        var \(members): [TemporalCondition<SwiftTLA._TemporalPredicate<Snapshot>>] = []
        \(loops)
        \(members).append(\(condition))
        \(String(repeating: "}\n", count: property.bindings.count))
        result[.\(propertyCase)] = .all(\(members))
        }
        """
        // The ids of the claim's members, in the order of its conjunction, so that a report names the one that fails.
        let id = bound.count == 1 ? "SwiftTLA._reportValue(\(bound[0]))"
            : "[" + bound.map { "SwiftTLA._reportValue(\($0))" }.joined(separator: ", ") + "].joined(separator: \", \")"
        let ids = """
        if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) {
        var _ids: [\(nativeStringType)] = []
        \(loops)
        _ids.append(\(id))
        \(String(repeating: "}\n", count: property.bindings.count))
        result[.\(propertyCase)] = _ids
        }
        """
        return (declaration, check, ids)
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
