import SwiftTLA
import SwiftSyntax

struct FieldIdentityArgumentSource {
    let name: String
    let marker: String

    var parameter: String { "\(name): SwiftTLA._NativeFieldValue<\(marker)>" }
    var capture: String { "let _fieldArgument0 = SwiftTLA._nativeCaptureActionArgument(\(name), at: \(marker).self)" }
    var capturedArgument: String { "\(name): _fieldArgument0" }
    var forwardedArgument: String { "\(name): \(name)" }
}

extension SwiftEmitter {
    func fieldIdentityArgument(_ action: ActionID) -> FieldIdentityArgumentSource? {
        guard let parameter = model.fieldIdentityPlans[action]?.parameter else { return nil }
        return .init(name: parameter.local, marker: parameter.site(in: action))
    }

    /// Emit the checked authored rows and the actual terminal frame as the one executable step body.
    func fieldIdentityStep(_ action: CompiledAction, plan: NativeFieldIdentityPlan, name: String) throws
        -> (declarations: [DeclSyntax], body: StepBody) {
        let parameterBinders = plan.parameter.map { [$0.binder] } ?? []
        guard action.bindings.map(\.binder) == parameterBinders, machineArguments.isEmpty, !convertsAuthoredStorage,
              program.layout.variables.allSatisfy({ stateMemberNames[$0.id] != nil }) else {
            throw unsupported("typed field step for \(name)")
        }

        var source = FieldStepSource(emitter: self, action: action.id, name: name, plan: plan)
        if let parameter = plan.parameter {
            guard program.bindingTypes[parameter.binder] == parameter.type, parameter.local == binder(parameter.binder),
                  model.api.actions.first(where: { $0.compiledAction == action.id })?.bindings.first?.isPublic == true else {
                throw source.mismatch("the argument declaration does not match the public scalar payload")
            }
        }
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
    private typealias Mutation = NativeFieldIdentityPlan.CollectionMutation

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
        let isLastReached = plan.lastReachedWrites[write.target] == write.ordinal
        let displaced = binder.displacedAssignmentTarget
        let targetMatches = if !isLastReached {
            displaced == write.target
        } else if plan.hasDisabledExit {
            // The scheduler may have seen a later write that frame completion pruned from the disabled suffix.
            displaced == nil || displaced == write.target
        } else {
            displaced == nil
        }
        guard write.ordinal == writes.count, writes[binder] == nil, targetMatches else {
            throw mismatch("write \(write.ordinal + 1) has a different order or destination")
        }
        evaluatingWrite = true
        defer { evaluatingWrite = false }
        let value: Operand
        let writer: String
        if let mutation = plan.deferredCollectionWrites[write.ordinal] {
            let target: VariableID
            let member: NativeFieldIdentityPlan.Value
            switch (mutation, write.value) {
            case (.insert, .insert(.read(.entry(let field)), let element)),
                 (.remove, .remove(.read(.entry(let field)), let element)),
                 (.append, .append(.read(.entry(let field)), let element)):
                target = field
                member = element
            default:
                throw mismatch("a deferred collection mutation must update its original field")
            }
            let inputs = try collectionInputs(mutation, actual: actual)
            guard target == write.target, inputs.base.operation == .stateVariable(target),
                  inputs.base.resultType == actual.resultType, inputs.base.children.isEmpty else {
                throw mismatch("a deferred collection mutation must update its original field")
            }
            value = try operand(member, actual: inputs.member)
            writer = "_nativeStageFieldMutation"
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

        case (.read(.parameter(let binder)), .boundValue(let actualBinder)) where actual.children.isEmpty:
            guard let parameter = plan.parameter, binder == actualBinder, binder == parameter.binder,
                  actual.resultType == parameter.type, let argument = emitter.fieldIdentityArgument(action) else {
                throw mismatch("an operand does not use its public action parameter")
            }
            return .init(local: argument.name, origin: argument.marker)

        case (.integer(let wanted), .value(.integer(let value))) where wanted == value && actual.resultType == .int:
            return try literal(.integer(value), actual: actual)

        case (.boolean(let wanted), .value(.boolean(let value))) where wanted == value && actual.resultType == .bool:
            return try literal(.boolean(value), actual: actual)

        case (.add(let left, let right), .add):
            return try binary("_nativeFieldAdd", lhs: left, rhs: right, actual: actual, checked: true)

        case (.subtract(let left, let right), .subtract):
            return try binary("_nativeFieldSubtract", lhs: left, rhs: right, actual: actual, checked: true)

        case (.multiply(let left, let right), .multiply):
            return try binary("_nativeFieldMultiply", lhs: left, rhs: right, actual: actual, checked: true)

        case (.quotient(let left, let right), .swiftQuotient):
            return try binary("_nativeFieldQuotient", lhs: left, rhs: right, actual: actual, checked: true)

        case (.remainder(let left, let right), .swiftRemainder):
            return try binary("_nativeFieldRemainder", lhs: left, rhs: right, actual: actual, checked: true)

        case (.lessThan(let left, let right), .lessThan):
            return try binary("_nativeFieldLess", lhs: left, rhs: right, actual: actual, checked: false)

        case (.lessOrEqual(let left, let right), .lessOrEqual):
            return try binary("_nativeFieldLessOrEqual", lhs: left, rhs: right, actual: actual, checked: false)

        case (.greaterThan(let left, let right), .greaterThan):
            return try binary("_nativeFieldGreater", lhs: left, rhs: right, actual: actual, checked: false)

        case (.greaterOrEqual(let left, let right), .greaterOrEqual):
            return try binary("_nativeFieldGreaterOrEqual", lhs: left, rhs: right, actual: actual, checked: false)

        case (.equal(let left, let right), .equal):
            return try binary("_nativeFieldEqual", lhs: left, rhs: right, actual: actual, checked: false)

        case (.notEqual(let left, let right), .notEqual):
            return try binary("_nativeFieldNotEqual", lhs: left, rhs: right, actual: actual, checked: false)

        case (.negate(let value), .negate):
            return try unary("_nativeFieldNegate", input: value, actual: actual, checked: true)

        case (.not(let value), .not):
            return try unary("_nativeFieldNot", input: value, actual: actual, checked: false)

        case (.and(let left, let right), .and):
            return try lazyBoolean("_nativeFieldAndReachesRight", lhs: left, rhs: right, actual: actual)

        case (.or(let left, let right), .or):
            return try lazyBoolean("_nativeFieldOrReachesRight", lhs: left, rhs: right, actual: actual)

        case (.insert(let set, let member), .union):
            return try collection(.insert, base: set, member: member, actual: actual)

        case (.remove(let set, let member), .setDifference):
            return try collection(.remove, base: set, member: member, actual: actual)

        case (.append(let sequence, let member), .tupleAppend):
            return try collection(.append, base: sequence, member: member, actual: actual)

        default:
            throw mismatch("the authored operand and resolved operation differ")
        }
    }

    private func collectionInputs(_ mutation: Mutation, actual: IRExpr) throws -> (base: IRExpr, member: IRExpr) {
        guard actual.children.count == 2 else { throw mismatch("a collection mutation requires a collection and member") }
        let base = actual.children[0]
        let member = actual.children[1]
        switch (mutation, actual.operation, actual.resultType) {
        case (.append, .tupleAppend, .array):
            return (base, member)
        case (.insert, .union, .set(let element)), (.remove, .setDifference, .set(let element)):
            switch member.operation {
            case .setLiteral where member.children.count == 1:
                return (base, member.children[0])
            case .value(.set(let members)) where members.count == 1:
                guard let value = members.first else { throw mismatch("missing mutated Set member") }
                return (base, IRExpr(operation: .value(value), resultType: element, children: []))
            default:
                throw mismatch("a Set mutation requires one member")
            }
        default:
            throw mismatch("the authored and resolved collection mutations differ")
        }
    }

    private mutating func collection(
        _ mutation: Mutation, base: NativeFieldIdentityPlan.Value, member: NativeFieldIdentityPlan.Value, actual: IRExpr
    ) throws -> Operand {
        let inputs = try collectionInputs(mutation, actual: actual)
        let left = try operand(base, actual: inputs.base)
        let right = try operand(member, actual: inputs.member)
        let function: String
        switch mutation {
        case .insert: function = "_nativeFieldInsert"
        case .remove: function = "_nativeFieldRemove"
        case .append: function = "_nativeFieldAppend"
        }
        return try compute(function, left, right, type: actual.resultType, checked: false)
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

    private mutating func unary(
        _ function: String, input: NativeFieldIdentityPlan.Value, actual: IRExpr, checked: Bool
    ) throws -> Operand {
        guard actual.children.count == 1 else { throw mismatch("the resolved unary operation does not have one operand") }
        let input = try operand(input, actual: actual.children[0])
        let occurrence = "_FieldOccurrence\(action.ordinal)_\(tags.count)"
        tags.append("""
        private enum \(occurrence): SwiftTLA._NativeFieldUnarySite {
            typealias Operand = \(input.origin)
        }
        """)
        let type = try emitter.swiftType(actual.resultType)
        let local = "_operand\(tags.count - 1)"
        lines.append("let \(local) = \(checked ? "try " : "")SwiftTLA.\(function)(\(input.argument), at: \(occurrence).self)")
        return .init(local: local, origin: "SwiftTLA._NativeFieldComputation<\(type), \(occurrence)>")
    }

    private mutating func binary(
        _ function: String, lhs: NativeFieldIdentityPlan.Value, rhs: NativeFieldIdentityPlan.Value, actual: IRExpr, checked: Bool
    ) throws -> Operand {
        guard actual.children.count == 2, !actual.operation.evaluatesRightOperandFirst else {
            throw mismatch("the resolved operation does not evaluate its two operands in authored order")
        }
        let left = try operand(lhs, actual: actual.children[0])
        let right = try operand(rhs, actual: actual.children[1])
        return try compute(function, left, right, type: actual.resultType, checked: checked, recordsAddition: actual.operation == .add)
    }

    private mutating func lazyBoolean(
        _ reachesRight: String, lhs: NativeFieldIdentityPlan.Value, rhs: NativeFieldIdentityPlan.Value, actual: IRExpr
    ) throws -> Operand {
        guard actual.children.count == 2 else { throw mismatch("the resolved Boolean operation does not have two operands") }
        let left = try operand(lhs, actual: actual.children[0])
        let start = lines.count
        let right = try operand(rhs, actual: actual.children[1])
        let reached = lines[start...].joined(separator: "\n")
        lines.removeSubrange(start...)
        let occurrence = tag(operands: (left, right))
        let local = "_operand\(tags.count - 1)"
        let type = try emitter.swiftType(actual.resultType)
        let origin = "SwiftTLA._NativeFieldComputation<\(type), \(occurrence)>"
        // Lower the conditional directly. Swift 6.4.3 SILGen can fail when a generic closure returns the typed RHS.
        lines.append("""
        let \(local): SwiftTLA._NativeFieldValue<\(origin)>
        if SwiftTLA.\(reachesRight)(\(left.argument), at: \(occurrence).self) {
            \(reached)
            \(local) = SwiftTLA._nativeFieldBooleanRight(\(right.argument), at: \(occurrence).self)
        } else {
            \(local) = SwiftTLA._nativeFieldBooleanLeft(\(left.argument), at: \(occurrence).self)
        }
        """)
        return .init(local: local, origin: origin)
    }

    private mutating func compute(
        _ function: String, _ left: Operand, _ right: Operand, type: CompiledValueType, checked: Bool, recordsAddition: Bool = false
    ) throws -> Operand {
        let valueType = try emitter.swiftType(type)
        let occurrence = tag(operands: (left, right))
        let local = "_operand\(tags.count - 1)"
        let call = "SwiftTLA.\(function)(\(left.argument), \(right.argument), at: \(occurrence).self)"
        let origin = "SwiftTLA._NativeFieldComputation<\(valueType), \(occurrence)>"
        // The ordered addition receipt stores Int assignments. Mixed histories belong to the action-choice recorder.
        if recordsAddition, evaluatingWrite, writes.values.allSatisfy({ emitter.program.variableTypes[$0.target] == .int }) {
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

    private func collectionMutationType(_ mutation: Mutation, field: VariableID) throws -> String {
        let tag: String
        let member: CompiledValueType
        switch (mutation, emitter.program.variableTypes[field]) {
        case (.insert, .set(let element)): (tag, member) = ("_NativeFieldSetInsertion", element)
        case (.remove, .set(let element)): (tag, member) = ("_NativeFieldSetRemoval", element)
        case (.append, .array(let element)): (tag, member) = ("_NativeFieldSequenceAppend", element)
        default: throw mismatch("the deferred collection mutation does not match the stored type")
        }
        return try "SwiftTLA.\(tag)<\(emitter.swiftType(member))>"
    }

    func declarations() throws -> (declarations: [DeclSyntax], body: StepBody) {
        let count = writes.count
        let positionDeclarations = try writes.values.sorted { $0.ordinal < $1.ordinal }.map { write in
            let index = write.ordinal
            let conformance: String
            let operation: String
            if let mutation = plan.deferredCollectionWrites[index] {
                conformance = index == 0 ? "_NativeStartCollectionWritePosition" : "_NativeCollectionWritePosition"
                operation = "typealias Mutation = \(try collectionMutationType(mutation, field: write.target))"
            } else {
                conformance = index == 0 ? "_NativeStartWritePosition" : "_NativeWritePosition"
                operation = ""
            }
            return """
            private enum \(phase(index)): SwiftTLA.\(conformance) {
                typealias Source = \(writeSources[index])
                typealias Field = \(try field(write.target))
                typealias Next = \(phase(index + 1))
                \(operation)
            }
            """
        }
        let captures = try entries.sorted { $0.ordinal < $1.ordinal }.map { id in
            "let _entry\(id.ordinal) = SwiftTLA._nativeCaptureField(state, \(try field(id)).self)"
        }
        let publishes = try plan.terminal.sorted { $0.key.ordinal < $1.key.ordinal }.map { id, position in
            let origin = try writeOrigin(field: id, position: position)
            let publisher = plan.deferredCollectionWrites[position] == nil ? "_nativePublishField" : "_nativePublishFieldMutation"
            return "SwiftTLA.\(publisher)(_write\(position), at: \(origin).self, to: &state, in: _scope\(count))"
        }
        let scopes = count == 0 ? [] : ["let _scope0 = SwiftTLA._nativeBeginFieldWrites(\(phase(0)).self)"]
        let discard = plan.hasDisabledExit && count > 0 ? ["_ = consume _scope\(count)"] : []
        let body = (captures + scopes + lines + publishes + discard).joined(separator: "\n")
        let terminal = count == 0 ? "" : "private enum \(phase(count)): SwiftTLA._NativeTerminalWritePosition {}"
        let parameter: String
        let argumentMarker: String?
        if let argument = emitter.fieldIdentityArgument(action), let type = plan.parameter?.type {
            parameter = ", \(argument.parameter)"
            argumentMarker = try """
            private enum \(argument.marker): SwiftTLA._NativeActionArgument {
                typealias Value = \(emitter.swiftType(type))
            }
            """
        } else {
            parameter = ""
            argumentMarker = nil
        }
        let checking = usesContext ? ", checking context: inout CheckingContext<CheckingRegisters>?" : ""
        let step = try nativeDeclarations("""
        /// \(name): the shared step with field and write identity at its operands and commit.
        @inline(__always)
        private static func \(emitter.stepBodyName(action))(_ state: inout State\(parameter)\(checking)) throws -> \(nativeBoolType) {
            \(body)
            return \(!plan.hasDisabledExit)
        }
        """)[0]
        let declarations = (argumentMarker.map { [$0] } ?? []) + tags + positionDeclarations + [terminal]
        let tags = try nativeDeclarations(declarations.joined(separator: "\n"))
        return (tags + [step], StepBody(variables: [], empties: [:], usesContext: usesContext, tracksArm: false,
            usesTypedState: true, declaration: step))
    }
}
