import SwiftTLA

extension CompiledEnums {
    /// Whether the variant `name` refers to itself through its payloads, directly or through other variants.
    package func isRecursiveVariant(_ name: String) -> Bool {
        var visited: Set<String> = []
        var pending = variants[name]?.cases.flatMap(\.payload) ?? []
        while let type = pending.popLast() {
            if case .named(let reference) = type {
                if reference == name { return true }
                guard visited.insert(reference).inserted, let variant = variants[reference] else { continue }
                pending.append(contentsOf: variant.cases.flatMap(\.payload))
            }
            pending.append(contentsOf: type.components)
        }
        return false
    }
}

/// A case declaration, its ordered pattern and its body travel together through checking and emission.
package struct CompiledVariantArm: Hashable, Sendable {
    enum Access: Hashable, Sendable {
        case field(String)
        case tupleElement(Int)
    }

    struct PayloadBinding: Hashable, Sendable {
        let binder: BinderID
        let type: CompiledValueType
        let access: Access
    }

    enum Slot: Hashable, Sendable {
        case ignored
        case bound(PayloadBinding)
    }

    let declaration: CompiledVariantCase
    let slots: [Slot]
    let body: IRExpr

    init(declaration: CompiledVariantCase, binders: [BinderID?], body: IRExpr) throws {
        guard binders.count == declaration.payload.count,
              declaration.labels.map({ $0.count == binders.count }) ?? true else {
            throw CompiledValueType.diagnostic("variant.\(declaration.name)",
                "case \(declaration.name) does not declare \(binders.count) payload values")
        }
        let slots: [Slot] = binders.enumerated().map { index, binder in
            guard let binder else { return .ignored }
            let access: Access = declaration.labels.map { Access.field($0[index]) } ?? .tupleElement(index + 1)
            return .bound(.init(binder: binder, type: declaration.payload[index], access: access))
        }
        self.init(declaration: declaration, slots: slots, body: body)
    }

    private init(declaration: CompiledVariantCase, slots: [Slot], body: IRExpr) {
        self.declaration = declaration
        self.slots = slots
        self.body = body
    }

    var boundPayloads: [PayloadBinding] {
        slots.compactMap { slot in
            if case .bound(let binding) = slot { return binding }
            return nil
        }
    }

    func replacingBody(_ body: IRExpr) -> Self {
        .init(declaration: declaration, slots: slots, body: body)
    }
}

/// A switch can cover only its matched case when it projects a payload after a guard.
package struct CompiledVariantSwitch: Hashable, Sendable {
    enum OperandRole: Hashable { case subject, body(Int) }

    let variant: CompiledVariantType
    let subject: IRExpr
    private let first: CompiledVariantArm
    private let remaining: [CompiledVariantArm]

    init(variant: CompiledVariantType, subject: IRExpr, first: CompiledVariantArm, remaining: [CompiledVariantArm]) throws {
        var seen: Set<CompiledVariantCase> = []
        let declared = Set(variant.cases)
        guard ([first] + remaining).allSatisfy({ declared.contains($0.declaration) && seen.insert($0.declaration).inserted }) else {
            throw CompiledValueType.diagnostic("variant.\(variant.name)", "duplicate or foreign case in the switch")
        }
        self.init(validated: variant, subject: subject, first: first, remaining: remaining)
    }

    private init(validated variant: CompiledVariantType, subject: IRExpr,
                 first: CompiledVariantArm, remaining: [CompiledVariantArm]) {
        self.variant = variant
        self.subject = subject
        self.first = first
        self.remaining = remaining
    }

    var arms: [CompiledVariantArm] { [first] + remaining }
    var armCount: Int { remaining.count + 1 }
    var coversAllCases: Bool { armCount == variant.cases.count }
    var boundBinders: [BinderID] { arms.flatMap { $0.boundPayloads.map(\.binder) } }

    func arm(at index: Int) -> CompiledVariantArm {
        index == 0 ? first : remaining[index - 1]
    }

    func forEachOperand(reversed: Bool = false, _ visit: (OperandRole, IRExpr) throws -> Void) rethrows {
        if !reversed { try visit(.subject, subject) }
        for offset in 0..<armCount {
            let index = reversed ? armCount - 1 - offset : offset
            try visit(.body(index), arm(at: index).body)
        }
        if reversed { try visit(.subject, subject) }
    }

    func mapOperands(_ transform: (OperandRole, IRExpr) throws -> IRExpr) rethrows -> Self {
        let subject = try transform(.subject, self.subject)
        let first = self.first.replacingBody(try transform(.body(0), self.first.body))
        let remaining = try self.remaining.enumerated().map { offset, arm in
            arm.replacingBody(try transform(.body(offset + 1), arm.body))
        }
        return .init(validated: variant, subject: subject, first: first, remaining: remaining)
    }

    /// The arms were resolved against one declaration, which must be the one the subject's type names.
    func validateSubject(_ type: CompiledValueType, in enums: CompiledEnums) throws {
        guard case .named(let name) = type, let declared = enums.variants[name] else {
            throw CompiledValueType.diagnostic("variant", "a switch reads a value of an enum with payloads, "
                + "not \(type.swiftType)")
        }
        if let foreign = arms.first(where: { !declared.cases.contains($0.declaration) }) {
            throw CompiledValueType.diagnostic("variant.\(name)", "\(name) has no case \(foreign.declaration.name) "
                + "with \(foreign.slots.count) payload values")
        }
        guard declared == variant else {
            throw CompiledValueType.diagnostic("variant.\(name)", "the switch names the cases of a different declaration")
        }
    }

    /// The interpreter uses the same tag tests and lazy payload bindings as formal CASE/LET.
    func asCase() -> IRExpr {
        func branch(_ arm: CompiledVariantArm) -> CompiledCaseBranch {
            let tag = IRExpr(operation: .recordAccess(arm.declaration.tagField), children: [subject])
            let condition = IRExpr(operation: .equal, children: [tag, .value(.string(arm.declaration.tag))])
            var value = arm.body
            for binding in arm.boundPayloads.reversed() {
                let read: IRExpr
                switch binding.access {
                case .field(let name):
                    read = .init(operation: .recordAccess(name), children: [subject])
                case .tupleElement(let position):
                    let tuple = IRExpr(operation: .recordAccess(CompiledVariantCase.valuesField), children: [subject])
                    read = .init(operation: .tupleAccess(position), children: [tuple])
                }
                value = .init(operation: .letValue(binding.binder), children: [read, value])
            }
            return .init(condition: condition, value: value)
        }
        return .caseExpr(branch(first), remaining.map(branch), otherwise: nil)
    }
}
