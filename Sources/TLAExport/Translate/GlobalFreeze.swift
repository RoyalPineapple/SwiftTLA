import SwiftTLACheckedModel

/// The caller resolves the Swift key paths. Check the names and types against the
/// declaration before giving each map a private TLC discovery-level register.
package typealias FreezeSelection = (fields: [(source: String, formal: String)], goal: Int)

extension Translator {
    func freezeClauses(_ selection: FreezeSelection?, declarations: inout [TLADeclaration]) throws(ExportDefect) -> [TLA] {
        guard let selection else { return [] }
        guard !selection.fields.isEmpty, Set(selection.fields.map(\.formal)).count == selection.fields.count,
              names.declared.isDisjoint(with: ["TLCGet", "TLCSet"]) else {
            throw ExportDefect("Global freeze requires distinct fields and the standard TLCGet and TLCSet operators")
        }
        guard words != nil || Int32(exactly: selection.goal) != nil else {
            throw ExportDefect("The freeze goal does not fit the model's integer encoding")
        }
        let goal = try expression(.int(selection.goal, at: model.span), .init()).tla
        let key = fresh("key")
        let get = TLAName(known: "TLCGet"), set = TLAName(known: "TLCSet")
        let level = TLA.call(get, [.string("level")])
        // The registers are per worker and the level is the breadth-first depth, so TLC must run
        // one breadth-first worker. TLC stops at this assumption under any other setting.
        let config = TLA.call(get, [.string("config")])
        declarations.append(.assume(.infix(.and,
            .infix(.equal, .field(config, TLAName(known: "worker")), .int(1)),
            .infix(.equal, .field(config, TLAName(known: "mode")), .string("bfs")))))
        var filters: [TLA] = [], updates: [TLA] = []
        for (index, field) in selection.fields.enumerated() {
            guard let position = model.fields.firstIndex(where: { $0.name.swift == field.source }),
                  names.fields[position].text == field.formal,
                  let map = model.fields[position].type.mapTypes, map.key == .string, map.value == .int else {
                throw ExportDefect("Expected a [String: Int] or TotalMap<String, Int> state field for global freeze")
            }
            let slot = TLA.int(index + 2)
            declarations.append(.assume(.call(set, [slot, .int(0)])))
            let hit = TLA.call(get, [slot])
            let unseen = TLA.infix(.equal, hit, .int(0))
            let current = TLA.name(names.fields[position]), next = TLA.prime(current)
            let allowed = TLA.infix(.or, unseen, .infix(.less, level, hit))
            filters.append(.infix(.or, allowed, .infix(.equal, next, current)))
            let matches = TLA.infix(.equal, .apply(next, [.name(key)]), goal)
            let containsGoal = TLA.quantified(.exists, key, in: .prefix(.domain, next), matches)
            let record = TLA.call(set, [slot, .infix(.plus, level, .int(1))])
            updates.append(.infix(.implies, .infix(.and, unseen, containsGoal), record))
        }
        // No move may record a discovery until all frozen fields have accepted it.
        return filters + updates
    }
}
