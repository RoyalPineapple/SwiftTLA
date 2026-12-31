import SwiftTLACheckedModel

extension OperationEffects.Ports {
    package var nestedInboxes: String {
        let entries = nested.sorted { $0.key.lexicographicallyPrecedes($1.key) }
        return "[" + entries.map { ".init(\($0.key), \($0.value))" }.joined(separator: ", ") + "]"
    }

    /// Nil is missing evidence. Zero and a checked unbounded rate both have rows.
    package func demand(for link: String?) -> Int? {
        guard let link else { return outputs }
        return links[link]
    }
}

extension OperationEffects {
    /// Select only the already bound turn site. A dictionary key or an earlier copy
    /// coming or going changes a turn's ordinal, never this path of physical roles.
    package func turnSelector(site: String, link: String?, owned: Bool, physical: Bool = false,
                              nested: Bool = false) -> String? {
        let turns = physical ? network ?? self.turns : self.turns
        let missing = nested ? "[.init([], SwiftTLA.LinkSlots.uncountable)]" : "SwiftTLA.LinkSlots.uncountable"
        if nested, turns.values.allSatisfy({ $0.nested.isEmpty }) { return "return []" }
        var cases: [String] = []
        let entries = turns.keys.sorted {
            if $0.boxes != $1.boxes { return $0.boxes.lexicographicallyPrecedes($1.boxes) }
            if $0.number != $1.number { return $0.number < $1.number }
            return ($0.input ?? -1) < ($1.input ?? -1)
        }
        for turn in entries where owned || turn.roles.isEmpty {
            guard let row = turns[turn], let count = row.demand(for: link) else { return nil }
            let demand = nested ? row.nestedInboxes : String(count)
            var cursor = site
            var tests: [String] = []
            if owned {
                let boxes = turn.boxes.isEmpty ? [0] : turn.boxes
                for (depth, box) in boxes.enumerated() {
                    if depth > 0 {
                        tests.append("\(cursor).inner.count == 1")
                        cursor += ".inner[0]"
                    }
                    tests.append("\(cursor).box == \(box)")
                }
                tests.append("\(cursor).inner.isEmpty")
                if let input = turn.input { tests.append("\(cursor)._receiving == \(input)") }
                cursor += ".turn"
            }
            tests.append("\(cursor) == \(turn.number)")
            cases.append("if \(tests.joined(separator: ", ")) { return \(demand) }")
        }
        return (cases + ["return " + missing]).joined(separator: "\n")
    }
}

extension Gate.Result {
    /// Names bind at compilation. Neither the actor nor its holder receives a dictionary
    /// of operations or a description of a call to evaluate.
    package func demandDeclarations(module: String) -> String {
        var declarations: [String] = []
        for record in memberRecords {
            guard let table = effects[record.key] else { continue }
            let destinations: [String?] = [nil] + table.destinations.sorted().map(Optional.some)
            for operation in table.operations.keys.sorted() {
                guard let row = table.operations[operation] else { continue }
                if table.hasMembers {
                    let field = record.demandName(module: module, operation: operation, link: "$nested")
                    declarations.append("nonisolated var \(field): [SwiftTLA.LinkSlots.Nested] { \(row.nestedInboxes) }")
                }
                for link in destinations {
                    let field = record.demandName(module: module, operation: operation, link: link)
                    guard let value = row.demand(for: link) else { continue }
                    declarations.append("nonisolated var \(field): Swift.Int { \(value) }")
                }
            }
            if table.hasMembers {
                for network in [false, true] {
                    let operation: String? = network ? "$network" : nil
                    let name = record.demandName(module: module, operation: operation, link: "$nested")
                    let site = network ? "SwiftTLA._OwnedTurn" : "Swift.Int"
                    guard let selection = table.turnSelector(site: "_site", link: nil, owned: network,
                                                             physical: network, nested: true) else { continue }
                    declarations.append("""
                        nonisolated func \(name)(_ _site: \(site)) -> [SwiftTLA.LinkSlots.Nested] {
                            \(selection)
                        }
                        """)
                }
            }
            for link in destinations + table.outboxes.map(Optional.some) {
                let field = record.demandName(module: module, operation: nil, link: link)
                if table.hasMembers,
                   let selection = table.turnSelector(site: "_site", link: link, owned: true, physical: true) {
                    let routed = record.demandName(module: module, operation: "$network", link: link)
                    declarations.append("""
                        nonisolated func \(routed)(_ _site: SwiftTLA._OwnedTurn) -> Swift.Int {
                            \(table.network == nil ? "return \(field)(_site)" : selection)
                        }
                        """)
                }
                if let link, table.outboxes.contains(link) { continue }
                for owned in [false, true] {
                    let site = owned ? "SwiftTLA._OwnedTurn" : "Swift.Int"
                    guard let selection = table.turnSelector(site: "_site", link: link, owned: owned) else { continue }
                    declarations.append("""
                        nonisolated func \(field)(_ _site: \(site)) -> Swift.Int {
                            \(selection)
                        }
                        """)
                }
            }
        }
        return declarations.joined(separator: "\n")
    }
}

extension Gate.EnabledSite {
    package static let ownRole = "self"
    package static func insideCaseName(_ handle: String) -> String { "_inside_" + handle }

    /// The checked role path lifts the authored turn to the actual Swift machine
    /// action. No action index or name is interpreted by the running model.
    package static func selector(_ sites: [Self], named type: String, action: String) -> String {
        let cases = sites.map { "case `\($0.name)`" }
        let lifts = sites.map { target -> String in
            var selected = ".`\(target.name)`"
            if target.ownBox {
                selected = ".`\(insideCaseName(ownRole))`(\(selected))"
            }
            for handle in target.handles.reversed() {
                selected = ".`\(insideCaseName(handle))`(\(selected))"
            }
            return "case .`\(target.name)`: return \(selected)"
        }
        return """
            enum \(type): Swift.Sendable {
                \(cases.joined(separator: "\n"))

                var selected: \(action) {
                    switch self {
                    \(lifts.joined(separator: "\n"))
                    }
                }
            }
            """
    }
}

extension Gate.Result {
    package func enabledDeclarations(module: String) -> String {
        memberRecords.compactMap { record -> String? in
            guard record.canNameMachine, let sites = enabledMembers[record.key], !sites.isEmpty else { return nil }
            return Gate.EnabledSite.selector(sites, named: record.enabledName(module: module),
                action: "SwiftTLA._CheckedSubject<" + record.name + ">.Action")
        }.joined(separator: "\n")
    }
}
