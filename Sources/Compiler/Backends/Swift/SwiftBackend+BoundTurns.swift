import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// Position changes come from the bound continuation. The imported module
    /// provides access to the private step and its owned receiver.
    static func boundTurns(_ binding: Gate.Result.Binding) throws -> String {
        let declaration = binding.declaration
        guard let header = binding.owner.header, header.output == nil else {
            throw SourceParseDiagnostic(message: "This owned binding requires a checked output route.", source: declaration.name)
        }
        if binding.receivers.isEmpty && binding.owner.processes.isEmpty && binding.owner.sites.isEmpty {
            return """
                public static func _turns<E: Swift.Error>(_ _model: Model, _ _visit: (SwiftTLA._OwnedTurn) throws(E) -> Void) throws(E) {}
                public static func _turnName(_ _turn: SwiftTLA._OwnedTurn) -> Swift.String {
                    Swift.preconditionFailure("An input-only value has no internal turn.")
                }
                public static func _finished(_ _model: Model) -> Swift.Bool { true }
                public static func _turnIsCurrent(_ _turn: SwiftTLA._OwnedTurn, on _model: Model) -> Swift.Bool { false }
                public static func _take(_ _turn: SwiftTLA._OwnedTurn, on _model: inout Model,
                                         includeStutters: Swift.Bool, choices _: SwiftTLA.ChoiceScript?,
                                         assertions _: SwiftTLA._AuthoredAssertions?) throws -> Swift.Bool { false }
                """
        }
        var names: [String] = []
        var visits: [String] = []
        var cases: [String] = []
        var current: [String] = []
        var finished: [String] = []
        for process in binding.owner.processes where process.path.isEmpty {
            guard process.family == nil, let plan = process.plan, plan.entry == 0,
                  plan.locals.isEmpty, !plan.storesFrames, plan.waiting == nil else {
                throw SourceParseDiagnostic(message: "This process needs bound frame storage.", source: declaration.name)
            }
            let slot = "_swiftTLAPosition_" + process.name.unescapedSwift
            if !plan.canOmitPosition { finished.append("_model.\(slot) == \(plan.turns.count)") }
            for (index, turn) in plan.turns.enumerated() {
                guard turn.inputs.isEmpty, turn.resultKind == .unit, !turn.asksEnabledness,
                      turn.call == nil, turn.captures.isEmpty, turn.bindings.isEmpty, !turn.isImplicit,
                      turn.completed.count == 1, case .assign(let field, let value, _) = turn.completed[0],
                      field == process.position, case .enumCase(let next, _) = value.kind else {
                    throw SourceParseDiagnostic(message: "This turn needs a bound continuation.", source: declaration.name)
                }
                let ordinal = visits.count + 1
                names.append("case \(ordinal): return \(String(reflecting: turn.sourceLabel))")
                visits.append("try _visit(.init(number: \(ordinal), box: 0, turn: \(ordinal)))")
                let position = "\(slot) == \(index)"
                current.append("case \(ordinal): return " + (plan.canOmitPosition ? "true" : "_model.\(position)"))
                let entry = plan.canOmitPosition ? "" : "guard _root.\(position) else { return false }"
                let update = plan.canOmitPosition ? "" : "_root.\(slot) = \(next)"
                cases.append("""
                    case \(ordinal):
                        \(entry)
                        try SwiftTLA._authoredStep(_root.\(Gate.Record.stepAccess(turn.name))(
                            _swiftTLAChoices: _choices, _swiftTLAAssertions: _assertions))
                        \(update)
                        return true
                    """)
            }
        }
        guard visits.count == binding.owner.sites.count else {
            throw SourceParseDiagnostic(message: "The bound roster does not cover every declared site.", source: declaration.name)
        }
        let ownFinished = finished.isEmpty ? "true" : finished.joined(separator: " && ")
        var childTurns = "", childName = "Swift.preconditionFailure(\"A turn must belong to its checked site.\")"
        var childCase = "", childCurrent = "", complete = ownFinished
        if !binding.receivers.isEmpty {
            let (role, child) = try binding.boundReceiver
            childTurns = """
                var _number = \(visits.count + 1)
                try SwiftTLA._visitOwnedTurns(_model.\(role), box: 1, copy: nil, number: &_number, _visit)
                """
            childName = "return _turn.name(\(String(reflecting: role)), SwiftTLA._ownedTurnName(\(child).self, _turn))"
            complete += " && _model.\(role)._finished"
            childCurrent = "case 1: return _model.\(role)._turnIsCurrent(_turn._memberSite)"
            childCase = """
                        case 1:
                            return try _root._swiftTLAWith_\(role)(choices: _choices, assertions: _assertions) {
                                try SwiftTLA._takeOwnedTurn(_turn, on: &$0, includeStutters: true,
                                                            choices: _choices, assertions: _assertions)
                            }
                        """
        }
        return """
            public static func _turns<E: Swift.Error>(_ _model: Model, _ _visit: (SwiftTLA._OwnedTurn) throws(E) -> Void) throws(E) {
                \(visits.joined(separator: "\n"))
                \(childTurns)
            }
            public static func _turnName(_ _turn: SwiftTLA._OwnedTurn) -> Swift.String {
                if _turn.box == 0 {
                    switch _turn.turn {
                    \(names.joined(separator: "\n"))
                    default: break
                    }
                }
                \(childName)
            }
            public static func _finished(_ _model: Model) -> Swift.Bool {
                \(complete)
            }
            public static func _turnIsCurrent(_ _turn: SwiftTLA._OwnedTurn, on _model: Model) -> Swift.Bool {
                switch _turn.box {
                case 0:
                    switch _turn.turn {
                    \(current.joined(separator: "\n"))
                    default: return false
                    }
                \(childCurrent)
                default: return false
                }
            }
            public static func _take(_ _turn: SwiftTLA._OwnedTurn, on _model: inout Model, includeStutters: Swift.Bool,
                                     choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                throws -> Swift.Bool {
                do {
                    return try SwiftTLA._takeOwnedMove(on: &_model, includeStutters: includeStutters) { _root in
                        switch _turn.box {
                        case 0:
                            switch _turn.turn {
                            \(cases.joined(separator: "\n"))
                            default: return false
                            }
                        \(childCase)
                        default: return false
                        }
                    }
                } catch is SwiftTLA.Refusal {
                    return false
                }
            }
            """
    }
}
