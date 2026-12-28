import SwiftTLACheckedModel
import SwiftTLAFormalStrings
import SwiftTLAIntegerEncoding

private struct InitialBinding {
    let index: Int
    let name: TLAName
    let values: [TLA]
    let choice: Bool
    let defined: TLA?

    /// Reach a later failure only through the values this initializer can produce.
    func bind(_ body: TLA, collectingEvents: Bool) -> TLA {
        if choice {
            if collectingEvents { return .prefix(.bigUnion, .map(body, name, in: values[0])) }
            return .quantified(.exists, name, in: values[0], body)
        }
        let branches = values.map { TLA.letIn(name, $0, body) }
        return branches.dropFirst().reduce(branches[0]) { .infix(collectingEvents ? .union : .or, $0, $1) }
    }
}

extension Translator {
    /// Enumerate starting choices in initializer order, stopping at the first invalid
    /// expression of each branch. The resulting predicate reads no state variables.
    func initialFailure(_ order: [(index: Int, readsState: Bool)]) throws(ExportDefect)
        -> (predicate: TLA, record: TLA?, events: TLA?)? {
        var scope = Scope()
        var bindings: [InitialBinding] = []
        for (index, _) in order {
            let field = model.fields[index]
            let name = fresh("initial_" + names.fields[index].text)
            switch field.start {
            case .value(let input):
                let value = try expression(input, scope)
                var defined = value.defined
                // The ordinary integer encoding makes a failed TLC arithmetic evaluation
                // an error. Ask it to evaluate a checked sum even when no later field uses it.
                if words == nil, case .apply(.intAdd, let parts) = input.kind {
                    var operands: [TLA] = []
                    for part in parts { operands.append(try expression(part, scope).tla) }
                    let evaluated = try belongs(value.tla, to: .int).reporting(.overflow("addition", operands))
                    defined = Defined.all([defined, evaluated])
                }
                bindings.append(.init(index: index, name: name, values: [value.tla], choice: false, defined: defined))
            case .anyOf(let input):
                if case .enumeration(let family) = field.type, family.isUnion, case .setLiteral(let items) = input.kind, !items.isEmpty {
                    var values: [Translated] = []
                    for item in items { values.append(try expression(item, scope)) }
                    bindings.append(.init(index: index, name: name, values: values.map(\.tla), choice: false,
                        defined: Defined.all(values.map(\.defined))))
                } else {
                    let domain = try members(input, scope)
                    bindings.append(.init(index: index, name: name, values: [domain.tla], choice: true, defined: domain.defined))
                }
            }
            scope.assigned[index] = .name(name)
        }

        let choices = model.fields.contains { if case .anyOf = $0.start { true } else { false } }
        let canReport = bindings.compactMap(\.defined).allSatisfy { $0.failure?.complete == true }
        var failure: TLA?
        var report: TLA?
        for offset in bindings.indices.reversed() {
            let binding = bindings[offset]
            failure = failure.map { binding.bind($0, collectingEvents: false) }
            report = report.map { binding.bind($0, collectingEvents: choices) }
            guard let defined = binding.defined else { continue }
            failure = failure.map { .ifThenElse(defined, $0, .bool(true)) } ?? .prefix(.not, defined)
            if canReport, let detail = defined.failure {
                let event = initialEvent(binding.index, detail, before: bindings.prefix(offset))
                let empty: TLA = choices ? .set([]) : .bool(false)
                report = .ifThenElse(defined, report ?? empty, choices ? .set([event]) : event)
            }
        }
        guard let failure else { return nil }
        return (failure, choices ? nil : report, choices ? report : nil)
    }

    /// The field number identifies the initializer. The saved prefix is in formal
    /// name order, as in the native machine, even if assignments ran in another order.
    private func initialEvent(_ site: Int, _ detail: OrderedFailure, before: ArraySlice<InitialBinding>) -> TLA {
        let sorted = before.sorted { names.fields[$0.index].text < names.fields[$1.index].text }
        let prefix: [TLA] = sorted.map { binding in
            .record([(TLAName(known: "name"), .string(names.fields[binding.index].text)), (TLAName(known: "value"), .name(binding.name))])
        }
        return .record([
            (TLAName(known: "site"), .int(site)), (TLAName(known: "kind"), .apply(detail.value, [.int(1)])),
            (TLAName(known: "operands"), .apply(detail.value, [.int(2)])), (TLAName(known: "before"), .tuple(prefix))
        ])
    }
}

extension ExportedModule {
    package struct Probe: Equatable, Sendable {
        package let name: String
        package let tla: String
        package let configuration: String
    }

    /// The startup check stands alone. The optional event set describes failing bindings
    /// without imposing the native choice order on TLC sets.
    package func initialProbe(capturingRecord: Bool = false, capturingEvents: Bool = false) -> Probe? {
        guard let failure = checks.initialFailure else { return nil }
        var prefix = DeclarationNames.tlaDeclarationStem(identifiers.module.text + "__InitialFailureCheck")
        while tla.contains(prefix) || imports.values.contains(where: { $0.tla.contains(prefix) }) { prefix += "_" }
        let name = TLAName(known: prefix)
        let start = TLAName(known: prefix + "__ProbeInit")
        let next = TLAName(known: prefix + "__ProbeNext")
        let state = TLAName(known: prefix + "__ProbeState")
        let empty = TLA.infix(.and, .bool(false), .name(checks.initial))
        let initial = TLA.infix(.and, empty, .infix(.equal, .name(state), .int(0)))
        let step = TLA.infix(.and, .bool(false), .infix(.equal, .prime(.name(state)), .name(state)))
        var assumption = TLA.prefix(.not, .name(failure))
        var modules = [identifiers.module]
        if capturingRecord || capturingEvents {
            guard let record = capturingEvents ? checks.initialFailureEvents : checks.initialFailureRecord else { return nil }
            modules.append(TLAName(known: "TLC"))
            assumption = .infix(.and, .call(TLAName(known: "PrintT"), [.name(record)]), assumption)
        }
        let probe = TLAModule(name: name, extending: modules, [
            .variables([state]), .assume(assumption),
            .define(start, as: initial), .define(next, as: step)
        ], wordDefinitions: [], inheritsWords: ConfiguredInteger.isDeclared(in: tla))
        let lines = ["INIT \(start.text)", "NEXT \(next.text)"] + checks.constantLines + ["CHECK_DEADLOCK FALSE"]
        let configuration = lines.joined(separator: "\n") + "\n"
        return Probe(name: name.text, tla: FormalStringEncoding.declare(in: probe.text, configuration: configuration),
            configuration: configuration)
    }
}
