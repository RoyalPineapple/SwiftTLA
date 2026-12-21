import SwiftTLACheckedModel

extension Translator {
    /// Enumerate starting choices in initializer order, stopping at the first invalid
    /// expression of each branch. The resulting predicate reads no state variables.
    func initialFailure(_ order: [(index: Int, readsState: Bool)]) throws(ExportDefect) -> TLA? {
        var scope = Scope()
        var bindings: [(name: TLAName, values: [TLA], choice: Bool, defined: TLA?)] = []
        for (index, _) in order {
            let field = model.fields[index]
            let name = fresh("initial_" + names.fields[index].text)
            switch field.start {
            case .value(let input):
                let value = try expression(input, scope)
                var defined = value.defined
                // The ordinary integer encoding makes a failed TLC arithmetic evaluation
                // an error. Ask it to evaluate a checked sum even when no later field uses it.
                if words == nil, case .apply(.intAdd, _) = input.kind {
                    let evaluated = belongs(value.tla, to: .int)
                    defined = Defined.all([defined, evaluated])
                }
                bindings.append((name, [value.tla], false, defined))
            case .anyOf(let input):
                if case .enumeration(let family) = field.type, family.isUnion, case .setLiteral(let items) = input.kind, !items.isEmpty {
                    var values: [Translated] = []
                    for item in items { values.append(try expression(item, scope)) }
                    bindings.append((name, values.map(\.tla), false, Defined.all(values.map(\.defined))))
                } else {
                    let domain = try members(input, scope)
                    bindings.append((name, [domain.tla], true, domain.defined))
                }
            }
            scope.assigned[index] = .name(name)
        }

        var failure: TLA?
        for binding in bindings.reversed() {
            if let later = failure {
                if binding.choice {
                    failure = .quantified(.exists, binding.name, in: binding.values[0], later)
                } else {
                    let branches = binding.values.map { TLA.letIn(binding.name, $0, later) }
                    failure = branches.dropFirst().reduce(branches[0]) { .infix(.or, $0, $1) }
                }
            }
            if let defined = binding.defined {
                if let later = failure {
                    failure = .ifThenElse(defined, later, .bool(true))
                } else {
                    failure = .prefix(.not, defined)
                }
            }
        }
        return failure
    }
}

extension ExportedModule {
    package struct Probe: Equatable, Sendable {
        package let name: String
        package let tla: String
        package let configuration: String
    }

    /// Check the constant predicate in its own module. A failing ASSUME must
    /// not prevent TLC from exploring valid sibling states in the original module.
    package var initialProbe: Probe? {
        guard let failure = checks.initialFailure else { return nil }
        var prefix = identifiers.module.text + "__InitialFailureCheck"
        while tla.contains(prefix) { prefix += "_" }
        let name = TLAName(prefix)!
        let start = TLAName(prefix + "__ProbeInit")!
        let next = TLAName(prefix + "__ProbeNext")!
        let state = TLAName(prefix + "__ProbeState")!
        let empty = TLA.infix(.and, .bool(false), .name(checks.initial))
        let initial = TLA.infix(.and, empty, .infix(.equal, .name(state), .int(0)))
        let step = TLA.infix(.and, .bool(false), .infix(.equal, .prime(.name(state)), .name(state)))
        let probe = TLAModule(name: name, extending: [identifiers.module], [
            .variables([state]), .assume(.prefix(.not, .name(failure))),
            .define(start, as: initial), .define(next, as: step)
        ])
        let lines = ["INIT \(start.text)", "NEXT \(next.text)"] + checks.constantLines + ["CHECK_DEADLOCK FALSE"]
        return Probe(name: name.text, tla: probe.text, configuration: lines.joined(separator: "\n") + "\n")
    }
}
