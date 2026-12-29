import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// An owner input has a checked domain as well as a Swift signature.
    /// Enumeration and ingress both use that domain. A call inside an owned
    /// turn goes straight to the authored operation and has no ingress check.
    static func boundInputs(_ binding: Gate.Result.Binding) throws -> String {
        guard let model = binding.owner.resolvedOwner ?? binding.owner.model, let inputs = binding.owner.authoredInputs,
              inputs.count == binding.actionMethods.count else {
            throw SourceParseDiagnostic(message: "Resolve all input domains before binding this holder.", source: binding.declaration)
        }
        var declarations: [String] = []
        var entries: [String] = []
        var ingress: [String] = []
        var admission: [String] = []
        var apply: [String] = []
        var perform: [String] = []
        var calls: [String] = []
        for (index, input) in inputs.enumerated() {
            let header = binding.actionMethods[index].action
            let name = input.name.unescapedSwift
            let names = input.parameters.indices.map { "_v\($0)" }
            let values = zip(header.parameters, names).map { "\($0.label): \($1)" }
            let arguments = names.isEmpty ? "" : "(" + values.joined(separator: ", ") + ")"
            let pattern = names.isEmpty ? "" : "(" + names.map { "let " + $0 }.joined(separator: ", ") + ")"
            // Owner actions need an envelope only alongside a member's turns.
            func exposed(_ values: String) -> String {
                let item = ".\(name)\(values)"
                return binding.receivers.isEmpty ? item : "._input(\(item))"
            }
            var visit = "try _visit(\(exposed(arguments)))"
            var admitted: [String] = []
            for (offset, parameter) in input.parameters.enumerated().reversed() {
                let variable = names[offset]
                let domain: String
                switch parameter.domain {
                case .members(let expression):
                    // @In over an array is the checked set of its elements.
                    // Read the original collection in declaration order.
                    let collection: SwiftTLACheckedModel.Expr
                    if case .apply(.arrayElements, let parts) = expression.kind, parts.count == 1 {
                        collection = parts[0]
                    } else {
                        collection = expression
                    }
                    guard case .setting(let id) = collection.kind, model.settings.indices.contains(id.index),
                          binding.settingPaths[id.index] == nil else {
                        throw SourceParseDiagnostic(message: "This bound input needs a directly selectable domain.",
                            source: header.parameters[offset].syntax)
                    }
                    domain = "_model." + model.settings[id.index].name.swift
                case .sentByHolder:
                    // The holder supplies the actual value at its typed call.
                    // There is no independent root input for this parameter.
                    domain = "([] as [\(try binding.boundType(header.parameters[offset].type))])"
                case .wholeType where parameter.type == .bool:
                    domain = "[false, true]"
                default:
                    throw SourceParseDiagnostic(message: "This bound input needs a finite domain.",
                        source: header.parameters[offset].syntax)
                }
                visit = "for \(variable) in \(domain) {\n\(visit)\n}"
                admitted.insert("\(domain).contains(\(variable))", at: 0)
            }
            entries.append(visit)
            ingress.append("case \(exposed("")): return true")
            let check = admitted.isEmpty ? "true" : admitted.joined(separator: " && ")
            admission.append("case \(exposed(pattern)): return \(check)")
            let invocation = "_ = try _model._performStep(.\(name)\(arguments))"
            apply.append("""
                case \(exposed(pattern)):
                    \(invocation)
                    return true
                """)
            perform.append("case .\(name)\(pattern): \(invocation); return nil")
            let actual = names.map { $0 + ".tlaValue" }.joined(separator: ", ")
            let labels = header.parameters.map { String(reflecting: $0.label) }.joined(separator: ", ")
            let label = String(reflecting: input.name.tla ?? name)
            declarations.append("\(label): \(String(reflecting: name))")
            calls.append("case \(exposed(pattern)): return (.init(name: \(label), arguments: [\(actual)]), [\(labels)])")
        }
        let exhaustive = binding.receivers.isEmpty && binding.owner.sites.isEmpty
        let missed = exhaustive ? "" : "default: return false"
        let uncaught = exhaustive ? "" : "default: return nil"
        let unmatched = "default: throw SwiftTLA.SystemMachineError.memberMismatch"
        let dispatch = apply.isEmpty ? "return false" : """
            guard _admitted || _acceptsArguments(_action, on: _model) else { return false }
            return SwiftTLA._stepInPlace {
                switch _action {
                \(apply.joined(separator: "\n"))
                \(missed)
                }
            } == true
            """
        if !binding.owner.sites.isEmpty { perform.append(unmatched) }
        return """
            public static var _ownerInputs: [Swift.String: Swift.String] {
                [\(declarations.isEmpty ? ":" : declarations.joined(separator: ", "))]
            }
            public static func _isInput(_ action: Action) -> Swift.Bool {
                switch action {
                \(ingress.joined(separator: "\n"))
                \(missed)
                }
            }
            public static func _acceptsArguments(_ _action: Action, on _model: Model) -> Swift.Bool {
                switch _action {
                \(admission.joined(separator: "\n"))
                \(missed)
                }
            }
            public static func _visitOwnerInputs(_ _model: Model, pools _: SwiftTLA.MemberIDPools, _ _visit: (Action) throws -> Void) throws {
                \(entries.joined(separator: "\n"))
            }
            public static func _apply(_ _action: Action, on _model: inout Model, admitted _admitted: Swift.Bool) -> Swift.Bool {
                \(dispatch)
            }
            public static func perform(_ _action: OwnAction, on _model: inout Model) throws -> SwiftTLA.TransitionEffectObservation? {
                switch _action {
                \(perform.joined(separator: "\n"))
                }
            }
            public static func _inputCall(_ action: Action) -> (SwiftTLA.FormalActionCall, [Swift.String])? {
                switch action {
                \(calls.joined(separator: "\n"))
                \(uncaught)
                }
            }
            """
    }
}
