import CoreFoundation
import Foundation
import SwiftTLA
import SwiftTLAFormalStrings
import SwiftTLAIntegerEncoding

package enum TLCTraceError: Error, Equatable, Sendable {
    case dotIsNotTraceEvidence
    case invalidUTF8
    case malformedJSON
    case missingStates
    case invalidState(Int)
    case ambiguousState(Int)
    case invalidAction(Int)
    case ambiguousAction(Int)
}

package struct TLCTraceParser: Sendable {
    private let decodesConfiguredInt64: Bool

    private let position: PositionProjection?

    package init(decodesConfiguredInt64: Bool = false, position: PositionProjection? = nil) {
        self.position = position
        self.decodesConfiguredInt64 = decodesConfiguredInt64
    }

    package func parseCounterexample(_ data: Data, states knownStates: some Collection<CanonicalState>,
        renderedActions: [RenderedAction] = []) throws -> GraphTrace {
        try parseCounterexample(data, renderedActions: renderedActions) { bindings, index, _, _ in
            let matches = Array(knownStates.lazy.filter { matchesBindings(bindings, state: $0) }.prefix(2))
            guard let match = matches.first else { throw TLCTraceError.invalidState(index) }
            guard matches.count == 1 else { throw TLCTraceError.ambiguousState(index) }
            return match
        }
    }

    /// Replays the BFS prefix so exploration-wide effects include off-witness branches.
    package func replayCounterexample<Machine: StateMachine>(
        _ data: Data, initialMachines: [Machine], renderedActions: [RenderedAction],
        maximumStates: Int, checkingDeadlock: Bool, globalFreeze: GlobalFreeze? = nil
    ) throws -> (trace: GraphTrace, final: Machine, finalIsDeadlocked: Bool?) {
        var exploration = try ExplorationPrefix(initialMachines: initialMachines, maximumStates: maximumStates, globalFreeze: globalFreeze)
        var machines: [Machine] = []
        var allowedActions: [Set<String>] = []
        let actionNames = Dictionary(uniqueKeysWithValues: renderedActions.map {
            ($0.sourceInvocationName, $0.renderedName)
        })
        typealias Matches = [Machine.Identity: (Machine, CanonicalState)]
        // A later step can name a row already visited en route to this one.
        // Retain only matches for positions in this particular trace.
        var evidence: [Machine.Identity: [Int: (states: Matches, actions: Set<String>)]] = [:]
        let trace = try parseCounterexample(data, renderedActions: renderedActions) { bindings, index, last, path in
            var matches: Matches = [:]
            var actions: Set<String> = []
            if let previous = machines.last {
                guard try previous.satisfiesStateConstraint() else { throw TLCTraceError.invalidState(index - 1) }
                var positions: [Int] = []
                var origin = previous.snapshot
                try exploration.visit(from: origin, terminal: last && !checkingDeadlock, begin: { source in
                    origin = source.snapshot
                    let state = try CanonicalState(source.exportedProjection(of: origin))
                    positions = (index..<path.count).filter { matchesBindings(path[$0 - 1], state: state) }
                }, observe: { action, next, permitted in
                    guard !positions.isEmpty else { return }
                    let state = try CanonicalState(next.exportedProjection(of: next.snapshot))
                    for position in positions where permitted || (!checkingDeadlock && position == path.count - 1) {
                        guard matchesBindings(path[position], state: state) else { continue }
                        let name = try next.formalCall(for: action).description
                        evidence[origin, default: [:]][position, default: ([:], [])].states[next.snapshot] = (next, state)
                        evidence[origin, default: [:]][position, default: ([:], [])].actions.insert(actionNames[name] ?? name)
                    }
                })
                if let result = evidence[previous.snapshot]?.removeValue(forKey: index) {
                    matches = result.states
                    actions = result.actions
                }
            } else {
                for machine in initialMachines {
                    let state = try CanonicalState(machine.exportedProjection(of: machine.snapshot))
                    if matchesBindings(bindings, state: state) { matches[machine.snapshot] = (machine, state) }
                }
            }
            guard let match = matches.values.first else { throw TLCTraceError.invalidState(index) }
            guard matches.count == 1 else { throw TLCTraceError.ambiguousState(index) }
            guard try match.0.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            machines.append(match.0)
            allowedActions.append(actions)
            return match.1
        }
        guard trace.cycleStartIndex == nil, trace.steps.count == machines.count,
              let final = machines.last else { throw GraphRunError.invalidLasso }
        for index in trace.steps.indices.dropFirst() {
            guard let action = trace.steps[index].action, allowedActions[index].contains(action) else {
                throw TLCTraceError.invalidAction(index - 1)
            }
        }
        let finalIsDeadlocked = checkingDeadlock ? try !exploration.visit(from: final.snapshot,
            terminal: true, checkingDeadlock: true, begin: { _ in }, observe: { _, _, _ in }) : nil
        return (trace, final, finalIsDeadlocked)
    }

    /// Simulation evidence is one sampled path, not a breadth-first search prefix.
    package func replaySampledCounterexample<Machine: StateMachine>(
        _ data: Data, initialMachines: [Machine], renderedActions: [RenderedAction],
        maximumDepth: Int, checkingDeadlock: Bool
    ) throws -> (trace: GraphTrace, final: Machine, finalIsDeadlocked: Bool?) {
        guard maximumDepth > 0 else { throw ExplorationError.invalidSimulationDepth(maximumDepth) }
        guard let initial = initialMachines.first else { throw ExplorationError.noInitialStates }
        var machines: [Machine] = []
        var allowedActions: [Set<String>] = []
        let actionNames = Dictionary(uniqueKeysWithValues: renderedActions.map {
            ($0.sourceInvocationName, $0.renderedName)
        })
        let trace = try parseCounterexample(data, renderedActions: renderedActions) { bindings, index, _, _ in
            var matches: [Machine.Identity: (Machine, CanonicalState)] = [:]
            var actions = Set<String>()
            func consider(_ machine: Machine, action: Machine.Action? = nil) throws {
                guard machine.hasSameConfiguration(as: initial) else { throw ExplorationError.configurationMismatch }
                guard try machine.satisfiesStateConstraint() else { return }
                let state = try CanonicalState(machine.exportedProjection(of: machine.snapshot))
                guard matchesBindings(bindings, state: state) else { return }
                matches[machine.snapshot] = (machine, state)
                if let action {
                    let name = try machine.formalCall(for: action).description
                    actions.insert(actionNames[name] ?? name)
                }
            }
            if let previous = machines.last {
                _ = try previous.visitSuccessors { action, next in
                    try consider(next, action: action)
                    return true
                }
            } else {
                for root in initialMachines { try consider(root) }
                if let projection = try? TLAJSONStateProjection(validatingJSON: bindings),
                   let selected = try initial.selectedInitialMachine(from: projection) { try consider(selected) }
            }
            guard let match = matches.values.first else { throw TLCTraceError.invalidState(index) }
            guard matches.count == 1 else { throw TLCTraceError.ambiguousState(index) }
            guard try match.0.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            machines.append(match.0)
            allowedActions.append(actions)
            return match.1
        }
        guard trace.cycleStartIndex == nil, trace.steps.count == machines.count,
              trace.steps.count - 1 <= maximumDepth,
              let final = machines.last else { throw TLCTraceError.missingStates }
        for index in trace.steps.indices.dropFirst() {
            guard let action = trace.steps[index].action, allowedActions[index].contains(action) else {
                throw TLCTraceError.invalidAction(index - 1)
            }
        }
        let finalIsDeadlocked = checkingDeadlock ? try !final.visitSuccessors({ _, _ in false }) : nil
        return (trace, final, finalIsDeadlocked)
    }

    private func matchesBindings(_ bindings: [String: Any], state: CanonicalState) -> Bool {
        state.bindings.count == bindings.count && state.bindings.allSatisfy { name, value in
            bindings[name].map { matchesJSON($0, value: value) } ?? false
        }
    }

    private func parseCounterexample(_ data: Data, renderedActions: [RenderedAction],
                                     resolve: ([String: Any], Int, Bool, [[String: Any]]) throws -> CanonicalState) throws -> GraphTrace {
        guard let source = String(data: data, encoding: .utf8) else { throw TLCTraceError.invalidUTF8 }
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("digraph"), !trimmed.hasPrefix("strict graph") else {
            throw TLCTraceError.dotIsNotTraceEvidence
        }
        let root: [String: Any]
        do { root = try decodeJSONObject(data, line: 1) }
        catch { throw TLCTraceError.malformedJSON }
        guard let counterexample = root["counterexample"] as? [String: Any],
              let variables = root["vars"] as? [String], !variables.isEmpty, Set(variables).count == variables.count,
              let rawStates = counterexample["state"] as? [Any], !rawStates.isEmpty,
              let rawActions = counterexample["action"] as? [Any]
        else { throw TLCTraceError.missingStates }
        let replies = ReplyWitnesses(renderedActions)
        var bits: [ReplyWitnesses.Bits] = []
        let path = try rawStates.enumerated().map { index, state in
            var bindings = try parseBindings(state, variables: variables, index: index)
            if !replies.fields.isEmpty {
                let actual = try replyBits(bindings, replies: replies, index: index)
                guard index != 0 || !actual.values.contains(true) else { throw TLCTraceError.invalidState(index) }
                bits.append(actual)
                for field in replies.fields { bindings.removeValue(forKey: field) }
            }
            return bindings
        }
        let states = try path.enumerated().map { index, bindings in
            try resolve(bindings, index, index == path.count - 1, path)
        }
        guard rawActions.count == states.count - 1 || rawActions.count == states.count else {
            throw TLCTraceError.invalidAction(rawActions.count)
        }
        let actions = try rawActions.enumerated().map { index, action in
            try parseAction(action, variables: variables, index: index, states: states,
                            renderedActions: renderedActions, replies: replies, bits: bits)
        }
        for (index, action) in actions.enumerated() where index < states.count - 1 {
            guard action.targetIndex == index + 1 else { throw TLCTraceError.invalidAction(index) }
        }
        let cycleStart = actions.count == states.count ? actions.last?.targetIndex : nil
        return GraphTrace(id: "tlc-counterexample",
            steps: [GraphTraceStep(state: states[0].key, action: nil)] + actions.map(\.step),
            cycleStartIndex: cycleStart)
    }

    private func parseBindings(_ raw: Any, variables: [String], index: Int) throws -> [String: Any] {
        guard let pair = raw as? [Any], pair.count == 2,
              Self.jsonInteger(pair[0]) == index + 1,
              let bindings = pair[1] as? [String: Any], Set(bindings.keys) == Set(variables)
        else { throw TLCTraceError.invalidState(index) }
        return try position?.traceBindings(bindings, at: index) ?? bindings
    }

    private func replyBits(_ bindings: [String: Any], replies: ReplyWitnesses, index: Int) throws -> ReplyWitnesses.Bits {
        var bits: ReplyWitnesses.Bits = [:]
        func read(_ value: Any?, field: String, copies: [String]) throws {
            if let raw = value as? NSNumber, CFGetTypeID(raw) == CFBooleanGetTypeID() {
                bits[.init(field: field, copies: copies)] = raw.boolValue
            } else if let entries = value as? [String: Any], !entries.isEmpty {
                for (id, flag) in entries { try read(flag, field: field, copies: copies + [id]) }
            } else {
                throw TLCTraceError.invalidState(index)
            }
        }
        for name in replies.fields { try read(bindings[name], field: name, copies: []) }
        guard replies.complete(bits) else { throw TLCTraceError.invalidState(index) }
        return bits
    }

    private func parseAction(
        _ raw: Any, variables: [String], index: Int, states: [CanonicalState], renderedActions: [RenderedAction],
        replies: ReplyWitnesses, bits: [ReplyWitnesses.Bits]
    ) throws -> (targetIndex: Int, step: GraphTraceStep) {
        guard let triple = raw as? [Any], triple.count == 3,
              let metadata = triple[1] as? [String: Any], let name = metadata["name"] as? String, !name.isEmpty
        else { throw TLCTraceError.invalidAction(index) }
        let source = try parseBindings(triple[0], variables: variables, index: index)
        guard states[index].bindings.allSatisfy({ name, value in
            source[name].map { matchesJSON($0, value: value) } ?? false
        }) else { throw TLCTraceError.invalidAction(index) }
        guard let targetPair = triple[2] as? [Any], targetPair.count == 2,
              let number = Self.jsonInteger(targetPair[0]), (1...states.count).contains(number) else {
            throw TLCTraceError.invalidAction(index)
        }
        let targetIndex = number - 1
        let target = try parseBindings(targetPair, variables: variables, index: targetIndex)
        guard states[targetIndex].bindings.allSatisfy({ name, value in
            target[name].map { matchesJSON($0, value: value) } ?? false
        }) else { throw TLCTraceError.invalidAction(index) }
        func validated(_ action: String?) throws -> (Int, GraphTraceStep) {
            if !bits.isEmpty {
                guard try replyBits(source, replies: replies, index: index) == bits[index],
                      try replyBits(target, replies: replies, index: targetIndex) == bits[targetIndex],
                      replies.agrees(action: action, before: bits[index], after: bits[targetIndex])
                else { throw TLCTraceError.invalidAction(index) }
            }
            return (targetIndex, GraphTraceStep(state: states[targetIndex].key, action: action))
        }
        if let location = metadata["location"] as? [String: Any],
           location["module"] as? String == "--TLA+ BUILTINS--" {
            let coordinates = ["beginLine", "beginColumn", "endLine", "endColumn"]
            guard name == "UnnamedAction", Set(location.keys) == Set(coordinates + ["module"]),
                  coordinates.allSatisfy({ key in
                      guard let number = location[key] as? NSNumber else { return false }
                      return TLAJSONValue.isIntegerNumber(number) && number.stringValue == "0"
                  }), states[index].key == states[targetIndex].key else {
                throw TLCTraceError.invalidAction(index)
            }
            return try validated(nil)
        }
        let parameters: [String]
        let context: [String: Any]
        if metadata["parameters"] == nil && metadata["context"] == nil {
            parameters = []
            context = [:]
        } else {
            guard let names = metadata["parameters"] as? [String], Set(names).count == names.count,
                  names.allSatisfy({ !$0.isEmpty }), let values = metadata["context"] as? [String: Any],
                  names.allSatisfy({ values[$0] != nil }) else { throw TLCTraceError.invalidAction(index) }
            parameters = names
            context = values
        }
        let action: String
        if renderedActions.isEmpty {
            guard parameters.isEmpty else { throw TLCTraceError.invalidAction(index) }
            action = name
        } else {
            let arguments = parameters.map { context[$0]! }
            let matches = try renderedActions.filter { candidate in
                // Generated process traces name exported steps. Only the native
                // action and reference trace use a procedure-qualified source name.
                let label = position == nil ? candidate.sourceName : candidate.emittedBaseName
                guard label.utf8.elementsEqual(name.utf8),
                      candidate.arguments.count == arguments.count else { return false }
                return try zip(arguments, candidate.arguments).allSatisfy { raw, value in
                    matchesJSON(raw, value: try CanonicalValue(value))
                }
            }
            guard let match = matches.first else { throw TLCTraceError.invalidAction(index) }
            guard matches.count == 1 else { throw TLCTraceError.ambiguousAction(index) }
            action = match.renderedName
        }
        return try validated(action)
    }

    private func matchesJSON(_ raw: Any, value: CanonicalValue) -> Bool {
        switch value {
        case .integer(let expected):
            if decodesConfiguredInt64, let parts = raw as? [Any], parts.count == 5,
               parts.first as? String == ConfiguredInteger.tag {
                let limbs = parts.dropFirst().compactMap(Self.jsonInteger)
                return ConfiguredInteger.decodeLimbs(limbs) == expected
            }
            guard let number = raw as? NSNumber, TLAJSONValue.isIntegerNumber(number), let actual = Int(number.stringValue) else { return false }
            return actual == expected
        case .boolean(let expected):
            guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
            return number.boolValue == expected
        case .string(let expected), .constant(let expected):
            guard let actual = raw as? String else { return false }
            if decodesConfiguredInt64, case .string = value {
                return FormalStringEncoding.decode(actual)?.utf8.elementsEqual(expected.utf8) == true
            }
            return actual.utf8.elementsEqual(expected.utf8)
        case .orderedTuple(let values):
            if let nilMarker = raw as? ProcessSlot.AmbiguousNil { return values.isEmpty || values == [nilMarker.present] }
            if values.isEmpty, let object = raw as? [String: Any], object.isEmpty { return true }
            guard let array = raw as? [Any], array.count == values.count else { return false }
            if decodesConfiguredInt64, array.first as? String == ConfiguredInteger.tag { return false }
            return zip(array, values).allSatisfy { matchesJSON($0, value: $1) }
        case .orderedSet(let values):
            guard let array = raw as? [Any], array.count == values.count else { return false }
            return matchesUnordered(array, values: values, matching: matchesJSON)
        case .orderedRecord(let fields):
            guard let object = raw as? [String: Any], object.count == fields.count else { return false }
            return fields.allSatisfy { field in
                let encoded = decodesConfiguredInt64 ? FormalStringEncoding.encode(field.name) : field.name
                guard let index = object.index(forKey: encoded) else { return false }
                let entry = object[index]
                return entry.key.utf8.elementsEqual(encoded.utf8)
                    && matchesJSON(entry.value, value: field.value)
            }
        case .orderedFunction(let entries):
            guard let object = raw as? [String: Any], object.count == entries.count else { return false }
            return matchesUnordered(Array(object), values: entries) { field, entry in
                let parsed = try? TLCValueParser.parse(field.key)
                let formalKey = if decodesConfiguredInt64 {
                    parsed.flatMap { try? $0.decodingConfiguredValues(formalStrings: true, int64: true) }
                } else {
                    parsed
                }
                let stringKey = decodesConfiguredInt64 ? FormalStringEncoding.decode(field.key) : field.key
                return (stringKey.map(CanonicalValue.string) == entry.key || formalKey == entry.key)
                    && matchesJSON(field.value, value: entry.value)
            }
        }
    }

    private static func jsonInteger(_ raw: Any) -> Int? {
        guard let number = raw as? NSNumber, TLAJSONValue.isIntegerNumber(number) else { return nil }
        return Int(number.stringValue)
    }

    /// Find a bijection: erased JSON values can match more than one typed member. The search is the
    /// `BipartiteMatching` machine, by augmenting paths. A run that throws counts as no bijection, so a
    /// defect shows as a mismatch, never as a match.
    private func matchesUnordered<Raw, Value>(
        _ raw: [Raw], values: [Value], matching: (Raw, Value) -> Bool
    ) -> Bool {
        let candidates = raw.map { item in values.indices.filter { matching(item, values[$0]) } }
        return (try? bipartiteMatching(candidates: candidates, rightCount: values.count)) != nil
    }
}
