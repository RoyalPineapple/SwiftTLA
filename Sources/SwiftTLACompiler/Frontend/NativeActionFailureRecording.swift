import SwiftTLA

extension SwiftEmitter {
    func reachedWriteSource(_ definition: IRDefinition, value: String, type: CompiledValueType) throws -> String {
        guard case .write(let binder, let target, _) = definition else { return "" }
        return try reachedWriteSource(binder: binder, target: target, projected: formalValue(value, type: type, receiver: "Self"))
    }

    func reachedWriteSource(binder: BinderID, target: VariableID, projected: String) -> String {
        "SwiftTLA._nativeRecordReachedWrite(&context, binding: \(binder.ordinal), target: \(target.ordinal), value: \(projected))"
    }

    func reachedWriteFailureSource(_ definition: IRDefinition, action: ActionID) -> String {
        guard case .write(let binder, let target, let arm) = definition else { return "" }
        let branch = arm.map(String.init) ?? "nil"
        return "SwiftTLA._nativeRecordReachedWriteFailure(&context, action: \(action.ordinal), branch: \(branch), "
            + "site: \(binder.ordinal), target: \(target.ordinal), reason: failure)"
    }

    func reachedWriteEvaluationSource(
        _ evaluation: String, definition: IRDefinition, action: ActionID, onFailure: String = "throw failure"
    ) -> String {
        """
        do {
            \(evaluation)
        } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
            \(reachedWriteFailureSource(definition, action: action))
            \(onFailure)
        }
        """
    }

    func actionBindingSource(
        _ definition: IRDefinition, action: ActionID, source: String, type: CompiledValueType, canThrow: Bool,
        scopesWrite: Bool = false, onFailure: String = "throw failure"
    ) throws -> String {
        let name = binder(definition.binder)
        let binding = "let \(name) = \(source)"
        guard definition.target != nil else { return binding }

        let evaluation: String
        if canThrow {
            let checked = reachedWriteEvaluationSource("\(name) = \(source)", definition: definition, action: action, onFailure: onFailure)
            evaluation = "let \(name): \(try swiftType(type))\n\(checked)"
        } else {
            evaluation = binding
        }
        let checkpoint = scopesWrite ? writeHistoryScopeSource + "\n" : ""
        return try evaluation + "\n" + checkpoint + reachedWriteSource(definition, value: name, type: type)
    }

    var writeHistoryScopeSource: String {
        """
        let _writeCheckpoint = SwiftTLA._nativeWriteHistoryCheckpoint(context)
        defer { SwiftTLA._nativeRewindWriteHistory(&context, to: _writeCheckpoint) }
        """
    }
}
