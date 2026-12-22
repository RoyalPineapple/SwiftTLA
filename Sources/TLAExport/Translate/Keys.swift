import SwiftTLACheckedModel
import SwiftTLAFormalStrings

extension Expr.KeyValue {
    var isConfigurationValue: Bool {
        switch self {
        case .int(let number): TLCConfigurationLiteral.accepts(number)
        case .string(let text): TLCConfigurationLiteral.accepts(text)
        case .modelValue: true
        }
    }
}

extension Translator {
    /// An atom in a TLC configuration uses its own spelling. A tuple or function
    /// in the module refers to the constant bound to that atom instead.
    func key(_ value: Expr.KeyValue, configuration: Bool) throws(ExportDefect) -> TLA {
        switch value {
        case .int(let number):
            guard number.magnitude <= Int32.max else { throw ExportDefect("Integer key outside TLC's integer range") }
            if number < 0 { needsIntegers() }
            return .int(number)
        case .string(let string): return .string(string)
        case .modelValue(let text):
            guard let token = configuration ? TLAName(field: text) : names.modelValueSymbols[text] else {
                throw ExportDefect("Invalid model value \(text)")
            }
            return .name(token)
        }
    }

    func keyConstants(_ declarations: inout [TLADeclaration]) throws(ExportDefect) -> [ExportedConfiguration.Constant] {
        let domains = model.keyDomains
        let configured = model.settings.allSatisfy { $0.value != nil }
        var constants: [ExportedConfiguration.Constant] = []
        for (name, parameter) in zip(names.keys, model.keyParameters) {
            let values = domains[parameter, default: []]
            let replace = values.contains { !$0.isConfigurationValue }
            var members: [TLA] = []
            for value in values { members.append(try key(value, configuration: !replace)) }
            let domain = TLA.set(members.sorted { $0.text < $1.text })
            if configured && replace {
                let definition = names.fresh("__SwiftTLAKeys_" + name.text)
                declarations.append(.define(definition, as: domain))
                constants.append(.init(name: name, value: definition.text, replacement: true))
            } else {
                constants.append(.init(name: name, value: configured ? domain.text : nil))
            }
        }
        return constants
    }
}

extension Translator {
    /// TLC permutes a whole domain directly. For a partially distinguished
    /// domain, retain just the permutations that preserve each class.
    func keySymmetry(
        _ classes: [[String]], declarations: inout [TLADeclaration], checks: inout ExportedConfiguration
    ) throws(ExportDefect) {
        guard checks.symmetries.isEmpty, !checks.assumptionsOnly, words == nil, model.refinements.isEmpty,
              names.taken.isDisjoint(with: DeclarationNames.tlc) else { return }
        let domains = model.keyDomains
        let eligible = model.keyParameters.filter { parameter in
            guard let values = domains[parameter], !values.isEmpty else { return false }
            return values.allSatisfy { if case .modelValue = $0 { true } else { false } }
        }
        guard !eligible.isEmpty else { return }
        let name = names.fresh((eligible.count == 1 ? eligible[0] : "TypeParameter") + "Symmetry")
        let permutations = TLAName(known: "Permutations")
        let group: TLA
        if eligible.count == 1, classes.count == 1, Set(classes[0].map(Expr.KeyValue.modelValue)) == domains[eligible[0]],
           let index = model.keyParameters.firstIndex(of: eligible[0]) {
            group = .call(permutations, [.name(names.keys[index])])
        } else {
            let constant = names.fresh(name.text + "Classes")
            declarations.append(.constants([constant]))
            var sets: [TLA] = []
            for members in classes {
                var values: [TLA] = []
                for member in members { values.append(try key(.modelValue(member), configuration: true)) }
                sets.append(.set(values))
            }
            checks.constants.append(.init(name: constant, value: TLA.set(sets).text))
            let p = names.fresh("__permutation"), c = names.fresh("__class"), k = names.fresh("__key")
            let swaps = TLA.call(permutations, [.prefix(.bigUnion, .name(constant))])
            let stays = TLA.infix(.isIn, .apply(.name(p), [.name(k)]), .name(c))
            group = .filter(p, in: swaps, .quantified(.forAll, c, in: .name(constant), .quantified(.forAll, k, in: .name(c), stays)))
        }
        needsTLC()
        declarations.append(.define(name, as: group))
        checks.symmetries.append(name)
        checks.derivedSymmetry = name
    }
}
