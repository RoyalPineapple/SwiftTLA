import SwiftTLA
import SwiftSyntax

extension SwiftEmitter {
    /// Emit the checked authored rows and the actual terminal frame as the one executable step body.
    func fieldIdentityStep(_ action: CompiledAction, plan: NativeFieldIdentityPlan, name: String) throws
        -> (declarations: [DeclSyntax], body: StepBody) {
        guard action.bindings.isEmpty, machineArguments.isEmpty, !convertsAuthoredStorage,
              program.layout.variables.allSatisfy({ stateMemberNames[$0.id] != nil }) else {
            throw unsupported("typed field step for \(name)")
        }

        var source = FieldStepSource(emitter: self, action: action.id, name: name, plan: plan)
        var pending: [IRAction] = [action.body]
        var rows = plan.rows[...]
        var terminal: [VariableID: Int] = [:]
        while let operation = pending.popLast() {
            switch operation {
            case .define(let binder, let value, let child):
                guard case .write(let write)? = rows.popFirst() else { throw source.mismatch("unexpected evaluated write") }
                try source.write(write, binder: binder, actual: value)
                pending.append(child)
            case .guard_(let value):
                if case .require(let condition)? = rows.first {
                    // The lowerer can insert a true frame guard. It contributes no authored evaluation.
                    if value.booleanConstant == true && condition != .boolean(true) { continue }
                    rows.removeFirst()
                    try source.require(condition, actual: value)
                } else if value.booleanConstant != true {
                    throw source.mismatch("unexpected guard")
                }
            case .assign(let target, let value):
                guard case .boundValue(let binder) = value.operation, value.children.isEmpty,
                      let write = source.writes[binder], write.target == target,
                      terminal.updateValue(write.ordinal, forKey: target) == nil else {
                    throw source.mismatch("a terminal assignment does not use its field's evaluated write")
                }
            case .and(let left, let right):
                pending.append(right)
                pending.append(left)
            case .unchanged:
                continue
            case .existsAction, .ifElse, .or:
                throw source.mismatch("unexpected action branch")
            }
        }
        guard rows.isEmpty, terminal == plan.terminal else {
            throw source.mismatch("missing evaluations or different last writes")
        }
        return try source.declarations()
    }
}

private struct FieldStepSource {
    private struct Operand {
        let local: String
        let origin: String

        var argument: String { "\(local), from: \(origin).self" }
    }

    let emitter: SwiftEmitter
    let action: ActionID
    let name: String
    let plan: NativeFieldIdentityPlan
    var writes: [BinderID: NativeFieldIdentityPlan.Write] = [:]
    private var entries: Set<VariableID> = []
    private var tags: [String] = []
    private var writeSources: [String] = []
    private var lines: [String] = []
    private var usesContext = false
    private var evaluatingWrite = false

    init(emitter: SwiftEmitter, action: ActionID, name: String, plan: NativeFieldIdentityPlan) {
        self.emitter = emitter
        self.action = action
        self.name = name
        self.plan = plan
    }

    func mismatch(_ detail: String) -> CompilationDiagnostic {
        .init(code: .compilationIdentityMismatch, stage: .validation, path: "native.action.\(name).fieldIdentity",
            expected: "the resolved operands and commit destinations of the authored assignment block",
            actual: detail, nextSafeAction: "Report the action whose generated Swift operands differ from the authored block.")
    }

    private func field(_ id: VariableID) throws -> String {
        guard let marker = plan.markers[id] else { throw mismatch("missing field marker for slot \(id.ordinal)") }
        return "State.\(marker)"
    }

    private func phase(_ index: Int) -> String { "_FieldPosition\(action.ordinal)_\(index)" }

    private func writeOrigin(field id: VariableID, position: Int) throws -> String {
        try "SwiftTLA._NativeWrite<\(field(id)), \(phase(position))>"
    }

    mutating func write(_ write: NativeFieldIdentityPlan.Write, binder: BinderID, actual: IRExpr) throws {
        guard write.ordinal == writes.count, writes[binder] == nil,
              binder.displacedAssignmentTarget == (plan.terminal[write.target] == write.ordinal ? nil : write.target) else {
            throw mismatch("write \(write.ordinal + 1) has a different order or destination")
        }
        evaluatingWrite = true
        defer { evaluatingWrite = false }
        let value: Operand
        let writer: String
        if plan.deferredSetWrites.contains(write.ordinal) {
            guard case .insert(.read(.entry(let field)), let member) = write.value, field == write.target,
                  actual.operation == .union, let base = actual.children.first,
                  base.operation == .stateVariable(field), base.resultType == actual.resultType, base.children.isEmpty else {
                throw mismatch("a deferred insertion must update its original Set")
            }
            value = try operand(member, actual: insertedMember(actual))
            writer = "_nativeStageFieldInsert"
        } else {
            value = try operand(write.value, actual: actual)
            writer = "_nativeWriteField"
        }
        let origin = try writeOrigin(field: write.target, position: write.ordinal)
        let writeName = "_write\(write.ordinal)"
        let from = write.ordinal
        let next = from + 1
        lines.append("let \(writeName) = SwiftTLA.\(writer)(\(value.argument), at: \(origin).self, in: _scope\(from))")
        lines.append("let _scope\(next) = SwiftTLA._nativeAdvanceFieldWrites(consume _scope\(from), after: \(writeName))")
        writes[binder] = write
        writeSources.append(value.origin)
    }

    mutating func require(_ condition: NativeFieldIdentityPlan.Value, actual: IRExpr) throws {
        guard actual.authoredArmOffset == nil, actual.guardObservation == nil else {
            throw mismatch("unexpected checking guard")
        }
        let value = try operand(condition, actual: actual)
        let occurrence = "_FieldPredicate\(action.ordinal)_\(tags.count)"
        tags.append("""
        private enum \(occurrence): SwiftTLA._NativeFieldPredicateSite {
            typealias Condition = \(value.origin)
        }
        """)
        lines.append("guard SwiftTLA._nativeFieldPredicate(\(value.argument), at: \(occurrence).self) else { return false }")
    }

    private mutating func operand(_ expected: NativeFieldIdentityPlan.Value, actual: IRExpr) throws -> Operand {
        switch (expected, actual.operation) {
        case (.read(.entry(let fieldID)), .stateVariable(let actualField)) where fieldID == actualField && actual.children.isEmpty:
            entries.insert(actualField)
            let marker = try field(fieldID)
            return .init(local: "_entry\(actualField.ordinal)", origin: "SwiftTLA._NativeEntry<\(marker)>")

        case (.read(.write(let fieldID, let position)), .boundValue(let actualBinder)) where actual.children.isEmpty:
            guard let write = writes[actualBinder], write.target == fieldID, write.ordinal == position else {
                throw mismatch("an operand does not use the latest preceding write to slot \(fieldID.ordinal)")
            }
            return .init(local: "_write\(write.ordinal)", origin: try writeOrigin(field: fieldID, position: position))

        case (.integer(let wanted), .value(.integer(let value))) where wanted == value && actual.resultType == .int:
            return try literal(.integer(value), actual: actual)

        case (.boolean(let wanted), .value(.boolean(let value))) where wanted == value && actual.resultType == .bool:
            return try literal(.boolean(value), actual: actual)

        case (.add(let left, let right), .add):
            return try binary("_nativeFieldAdd", lhs: left, rhs: right, actual: actual, checked: true)

        case (.lessThan(let left, let right), .lessThan):
            return try binary("_nativeFieldLess", lhs: left, rhs: right, actual: actual, checked: false)

        case (.insert(let set, let member), .union):
            let inserted = try insertedMember(actual)
            let left = try operand(set, actual: actual.children[0])
            let right = try operand(member, actual: inserted)
            return try compute("_nativeFieldInsert", left, right, type: actual.resultType, checked: false)

        default:
            throw mismatch("the authored operand and resolved operation differ")
        }
    }

    private func insertedMember(_ actual: IRExpr) throws -> IRExpr {
        guard actual.children.count == 2, case .set(let element) = actual.resultType else {
            throw mismatch("set insertion does not return a set")
        }
        let singleton = actual.children[1]
        switch singleton.operation {
        case .setLiteral where singleton.children.count == 1:
            return singleton.children[0]
        case .value(.set(let members)) where members.count == 1:
            guard let value = members.first else { throw mismatch("missing inserted member") }
            return IRExpr(operation: .value(value), resultType: element, children: [])
        default:
            throw mismatch("set insertion does not have one inserted member")
        }
    }

    private mutating func tag(operands: (Operand, Operand)? = nil) -> String {
        let name = "_FieldOccurrence\(action.ordinal)_\(tags.count)"
        if let (left, right) = operands {
            tags.append("""
            private enum \(name): SwiftTLA._NativeFieldBinarySite {
                typealias Left = \(left.origin)
                typealias Right = \(right.origin)
            }
            """)
        } else {
            tags.append("private enum \(name) {}")
        }
        return name
    }

    private mutating func literal(_ value: CompiledValue, actual: IRExpr) throws -> Operand {
        let spelling = try emitter.literal(value, as: actual.resultType)
        let type = try emitter.swiftType(actual.resultType)
        let occurrence = tag()
        let local = "_operand\(tags.count - 1)"
        lines.append("let \(local) = SwiftTLA._nativeFieldLiteral(\(spelling) as \(type), at: \(occurrence).self)")
        return .init(local: local, origin: "SwiftTLA._NativeFieldLiteral<\(type), \(occurrence)>")
    }

    private mutating func binary(
        _ function: String, lhs: NativeFieldIdentityPlan.Value, rhs: NativeFieldIdentityPlan.Value, actual: IRExpr, checked: Bool
    ) throws -> Operand {
        guard actual.children.count == 2 else { throw mismatch("the resolved operation has no operand pair") }
        let left = try operand(lhs, actual: actual.children[0])
        let right = try operand(rhs, actual: actual.children[1])
        return try compute(function, left, right, type: actual.resultType, checked: checked)
    }

    private mutating func compute(_ function: String, _ left: Operand, _ right: Operand,
                                  type: CompiledValueType, checked: Bool) throws -> Operand {
        let valueType = try emitter.swiftType(type)
        let occurrence = tag(operands: (left, right))
        let local = "_operand\(tags.count - 1)"
        let call = "SwiftTLA.\(function)(\(left.argument), \(right.argument), at: \(occurrence).self)"
        let origin = "SwiftTLA._NativeFieldComputation<\(valueType), \(occurrence)>"
        if checked, evaluatingWrite, writes.values.allSatisfy({ emitter.program.variableTypes[$0.target] == .int }) {
            usesContext = true
            let preceding = try writes.values.sorted { $0.ordinal < $1.ordinal }.map { write in
                let value = try writeOrigin(field: write.target, position: write.ordinal)
                return "SwiftTLA._nativeFieldFailureInt(_write\(write.ordinal), from: \(value).self)"
            }.joined(separator: ", ")
            lines.append("""
            let \(local): SwiftTLA._NativeFieldValue<\(origin)>
            do {
                \(local) = try \(call)
            } catch let failure as NativeMachineEvaluationError {
                SwiftTLA._recordNativeOrderedIntAssignmentFailure(&context, actionOrdinal: \(action.ordinal),
                    assignmentOrdinal: \(writes.count + 1), preceding: [\(preceding)], reason: failure)
                throw failure
            }
            """)
        } else {
            lines.append("let \(local) = \(checked ? "try " : "")\(call)")
        }
        return .init(local: local, origin: origin)
    }

    func declarations() throws -> (declarations: [DeclSyntax], body: StepBody) {
        let count = writes.count
        let positionDeclarations = try writes.values.sorted { $0.ordinal < $1.ordinal }.map { write in
            let index = write.ordinal
            let conformance = index == 0 ? "_NativeStartWritePosition" : "_NativeWritePosition"
            return """
            private enum \(phase(index)): SwiftTLA.\(conformance) {
                typealias Source = \(writeSources[index])
                typealias Field = \(try field(write.target))
                typealias Next = \(phase(index + 1))
            }
            """
        }
        let captures = try entries.sorted { $0.ordinal < $1.ordinal }.map { id in
            "let _entry\(id.ordinal) = SwiftTLA._nativeCaptureField(state, \(try field(id)).self)"
        }
        let publishes = try plan.terminal.sorted { $0.key.ordinal < $1.key.ordinal }.map { id, position in
            let origin = try writeOrigin(field: id, position: position)
            let publisher = plan.deferredSetWrites.contains(position) ? "_nativePublishFieldInsertion" : "_nativePublishField"
            return "SwiftTLA.\(publisher)(_write\(position), at: \(origin).self, to: &state, in: _scope\(count))"
        }
        let scopes = count == 0 ? [] : ["let _scope0 = SwiftTLA._nativeBeginFieldWrites(\(phase(0)).self)"]
        let body = (captures + scopes + lines + publishes).joined(separator: "\n")
        let terminal = count == 0 ? "" : "private enum \(phase(count)): SwiftTLA._NativeTerminalWritePosition {}"
        let checking = usesContext ? ", checking context: inout CheckingContext<CheckingRegisters>?" : ""
        let step = try nativeDeclarations("""
        /// \(name): the shared step with field and write identity at its operands and commit.
        @inline(__always)
        private static func \(emitter.stepBodyName(action))(_ state: inout State\(checking)) throws -> \(nativeBoolType) {
            \(body)
            return true
        }
        """)[0]
        let tags = try nativeDeclarations((tags + positionDeclarations + [terminal]).joined(separator: "\n"))
        return (tags + [step], StepBody(variables: [], empties: [:], usesContext: usesContext, tracksArm: false,
            usesTypedState: true, declaration: step))
    }
}
