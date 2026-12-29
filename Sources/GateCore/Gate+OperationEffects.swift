import SwiftTLACheckedModel

extension OperationEffects.Ports {
    /// Nil is missing evidence. Zero and a checked unbounded rate both have rows.
    package func demand(for link: String?) -> Int? {
        guard let link else { return outputs }
        return links[link]
    }
}

extension OperationEffects {
    /// Select only the already bound turn site. A dictionary key or an earlier copy
    /// coming or going changes a turn's ordinal, never this path of physical roles.
    package func turnSelector(site: String, link: String?, owned: Bool, physical: Bool = false) -> String? {
        let turns = physical ? network ?? self.turns : self.turns
        let missing = "SwiftTLA.LinkSlots.uncountable"
        var cases: [String] = []
        let entries = turns.keys.sorted {
            $0.boxes == $1.boxes ? $0.number < $1.number : $0.boxes.lexicographicallyPrecedes($1.boxes)
        }
        for turn in entries where owned || turn.roles.isEmpty {
            guard let count = turns[turn]?.demand(for: link) else { return nil }
            let demand = String(count)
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
                for link in destinations {
                    let field = record.demandName(module: module, operation: operation, link: link)
                    guard let value = row.demand(for: link) else { continue }
                    declarations.append("nonisolated var \(field): Swift.Int { \(value) }")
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
                action: record.name + ".Interleaving.Action")
        }.joined(separator: "\n")
    }
}
