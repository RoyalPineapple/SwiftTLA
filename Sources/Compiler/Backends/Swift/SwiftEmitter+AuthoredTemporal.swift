import SwiftTLA
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name

extension SwiftEmitter {
    /// The checker's test of the temporal claim `property`, the case at `ordinal` of `Property`. The gate supplies the
    /// claim's shape and parameters; the author's Swift getter supplies the values of its leaves in each state.
    mutating func authoredTemporalProperty(
        _ property: ModelProperty, at ordinal: Int, configurationParameters: String, arguments: String
    ) throws -> (declaration: String, check: String) {
        guard let authored = model.surface.authoredStruct, let name = authored.claimSwiftNames[property.name] else {
            throw unsupported("a temporal claim that is no property of the author's struct")
        }
        let function = "_temporal\(ordinal)"
        let propertyCase = property.identifier
        let parameters = property.temporal?.parameters ?? []
        let bound = parameters.indices.map { "_parameter\($0)" }
        let inputs: String?
        if let labels = authored.temporalLabels[property.name] {
            guard labels.count == bound.count else { throw unsupported("a temporal method whose parameters are not its domains") }
            inputs = zip(labels, bound).map { label, value in label.map { "\($0): \(value)" } ?? value }
                .joined(separator: ", ")
        } else {
            inputs = nil
        }
        // The values of each parameter: the author's own `@In` expression, evaluated on the state that binds the claim.
        let domains = authored.temporalDomains[property.name]
        if let domains, domains.count != parameters.count {
            throw unsupported("a temporal claim whose parameters are not its domains")
        }
        var values: [String] = []
        for (index, parameter) in parameters.enumerated() {
            if let function = domains?[index] {
                values.append("self.\(function)()")
            } else if let finite = everyValue(of: EmitterType(parameter.type, authored: nil)) {
                // A Bool or enum parameter written without `@In` ranges over every value of its type.
                values.append(finite)
            } else {
                throw unsupported("a temporal parameter with neither `@In` nor a finite type")
            }
        }
        var read = authored.reads.expression(name, on: "_model", query: "query", arguments: inputs)
        var needsQuery = authored.reads.contains(name)
        let readsTurn = property.temporal?.asksEnabledness(ofAnyOf: checked.processTurns, in: checked) ?? false
        let readiness = readsTurn ? ", needsReadiness: true" : ""
        // A property marked with a temporal word is the formula's Bool leaf.
        if let mark = authored.temporalMarks[property.name] {
            let source = mark.source.map { source in
                let getter = Name.unescaped(source)
                if authored.reads.contains(getter) { needsQuery = true }
                return authored.reads.expression(getter, on: "_model", query: "query") + ", "
            } ?? ""
            if mark.perId {
                guard let key = parameters.first, parameters.count == 1, let temporal = property.temporal else {
                    throw unsupported("a per-id temporal mark without one bound domain")
                }
                // Both forms compute all IDs at once. Only the fixed map
                // has a declared word. A changing domain also reports presence.
                let keyType = EmitterType(key.type, authored: nil).swift
                let resultType: String, word: String
                if case .eventuallyIfEver = temporal.shape {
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
        let moves = authored.moveClaims.contains(property.name)
        let body = authoredModelRead(read)
        let observation: String
        if moves {
            observation = """
            return .always(try SwiftTLA._authoredMove(from: state, to: nextState, load: { $0 }) {
                $1._swiftTLAPrevious_\(name)($0, reading: query)
            })
            """
        } else if let move = authored.temporalMoves[property.name] {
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
        let boundParameters = zip(bound, parameters).map { ", \($0): \(EmitterType($1.type, authored: nil).swift)" }.joined()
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
        let shape = property.temporal.map(Self.temporalSource) ?? ".always(.move)"
        let condition = "SwiftTLA._TemporalPredicate<Self>.bind(\(shape)\(readiness)) { \(captureList)state, nextState, query in "
            + "try Self.\(function)(in: state, nextState: nextState\(arguments)\(boundArguments), reading: query) }"
        guard !parameters.isEmpty else {
            return (declaration, "if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) { result[.\(propertyCase)] = (\(condition), nil) }")
        }
        let members = "_temporalMembers\(ordinal)"
        let loops = zip(bound, values).map { parameter, domain in
            "for \(parameter) in SwiftTLA._claimIds(\(domain)) {"
        }.joined(separator: "\n")
        let id = bound.count == 1 ? "SwiftTLA._reportValue(\(bound[0]))"
            : "[" + bound.map { "SwiftTLA._reportValue(\($0))" }.joined(separator: ", ") + "].joined(separator: \", \")"
        let labels = "_temporalLabels\(ordinal)"
        let check = """
        if SwiftTLA._nativeSetContains(checking, .\(propertyCase)) {
        var \(members): [TemporalCondition<SwiftTLA._TemporalPredicate<Self>>] = []
        var \(labels): [\(nativeStringType)] = []
        \(loops)
        \(members).append(\(condition))
        \(labels).append(\(id))
        \(String(repeating: "}\n", count: parameters.count))
        result[.\(propertyCase)] = (.all(\(members)), \(labels))
        }
        """
        return (declaration, check)
    }

    /// The shape of a temporal claim as a `TemporalCondition` source whose leaves say what each predicate reads: one
    /// state, or a move (`.alwaysStep`, which compares the states before and after a step).
    static func temporalSource(_ claim: Model.Temporal) -> String {
        func source(_ shape: Model.Temporal.Shape) -> String {
            switch shape {
            case .always: ".always(.state)"
            case .eventually: ".eventually(.state)"
            case .alwaysEventually: ".alwaysEventually(.state)"
            case .eventuallyAlways: ".eventuallyAlways(.state)"
            case .leadsTo: ".leadsTo(.state, .state)"
            case .eventuallyIfEver: ".eventuallyIfEver(.state, .state)"
            case .all(let shapes): ".all([\(shapes.map(source).joined(separator: ", "))])"
            case .conditional(_, let yes, let no): ".conditional(.state, then: \(source(yes)), else: \(source(no)))"
            case .alwaysStep: ".always(.move)"
            }
        }
        return source(claim.shape)
    }
}
