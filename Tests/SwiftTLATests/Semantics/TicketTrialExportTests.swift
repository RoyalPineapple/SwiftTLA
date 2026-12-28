import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity

let ticketMutations = [
    ("always", "ordinary + (request.ticket == nil ? 0 : 1)", "ordinary + 1"),
    ("twice", "ordinary + (request.ticket == nil ? 0 : 1)", "ordinary + (request.ticket == nil ? 0 : 2)"),
    ("misroute", ".reply(ticket: ticket, value: reply)", ".reply(ticket: ticket + 1, value: reply)")
]

/// Check the actual client claims. The independent single-transition probe
/// in SpecializedDeliveryPortTests also checks the underlying room directly.
@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct TicketTrialExportTests {
    private struct MissingGoal: Error { let name: String }

    @Test func bothClients() throws {
        for (root, code) in [("TicketTrial", 3), ("ReserveTicketTrial", 7)] {
            for stock in 0...2 {
                for capacity in 1...3 {
                    let module = try export(root, stock: stock, capacity: capacity)
                    let id = "trial-\(code)-\(stock)-\(capacity)"
                    let checks = module.checks
                    var safety = Set<TLAName>()
                    for invariant in ["startAndHead", "deliveryEnabled", "exactState"] {
                        let name = try #require(TLAName(invariant))
                        try #require(checks.claims[name] == .invariant)
                        safety.insert(name)
                    }
                    let move = try #require(TLAName("takesOnlyTheHead"))
                    try #require(checks.claims[move] == .temporal)
                    safety.insert(move)
                    let cfg = try checks.selecting(safety, checkDeadlock: false)
                    try #require(cfg.contains("PROPERTY \(move.text)"))
                    let rootModule = module.identifiers.module.text
                    let bundle = TLAModuleBundle.external(root: .init(name: rootModule, tla: module.tla, cfg: cfg))
                    let (count, _) = try pinnedTLCDistinctStates(bundle, id: id)
                    try #require(count == 7 + stock * (capacity == 1 ? 1 : 3))
                    print("R3Root\tTLC\t\(code)\t\(stock)\t\(capacity)\t\(count)")

                    // TLC stops at its first counterexample. Select exactly one
                    // authored probe and require that particular violation.
                    func reached(_ claim: String) throws -> Bool {
                        let name = try #require(TLAName(claim))
                        guard case .reachable(let probe) = checks.claims[name] else {
                            throw MissingGoal(name: claim)
                        }
                        let selection = try checks.selecting([name], checkDeadlock: false)
                        let run = try pinnedTLCRun(modules: [(rootModule, module.tla)],
                                                   root: rootModule, cfg: selection, id: id + "-" + claim)
                        if run.outcome == .completed {
                            try #require(run.output.contains(" \(count) distinct states found"), "\(run.output)")
                            return false
                        }
                        try #require(run.outcome == .safetyViolation &&
                                     run.output.contains("Invariant \(probe.text) is violated"), "\(run.output)")
                        return true
                    }

                    for amount in 1...2 {
                        for (suffix, ticket) in [("None", "None"), ("A", "1"), ("B", "2")] {
                            let key = String(amount) + suffix
                            let posted = try reached("posted" + key)
                            let delivered = try reached("delivered" + key)
                            #expect(posted)
                            #expect(delivered == (amount <= stock && (ticket == "None" || capacity >= 2)))
                            let input = posted ? "reached" : "notReached"
                            let output = delivered ? "reached" : "notReached"
                            print("R3\tTLC\t\(code)\t\(stock)\t\(capacity)\t\(amount)\t\(ticket)\t\(input)\t\(output)")
                        }
                    }
                }
            }
        }
    }

    @Test func editedHolderRefutesTheAuthoredInvariant() throws {
        for capacity in 1...3 {
            let module = try export("TicketTrial", stock: 2, capacity: capacity, mutate: true)
            let claim = capacity == 3 ? "exactState" : "deliveryEnabled"
            let name = try #require(TLAName(claim))
            try #require(module.checks.claims[name] == .invariant)
            let cfg = try module.checks.selecting([name], checkDeadlock: false)
            let root = module.identifiers.module.text
            let run = try pinnedTLCRun(modules: [(root, module.tla)], root: root, cfg: cfg, id: "trial-control-\(capacity)")
            try #require(run.outcome == .safetyViolation &&
                         run.output.contains("Invariant \(name.text) is violated"), "\(run.output)")
            print("R3Control\t\(ticketMutations[capacity - 1].0)\tTLC\t\(claim)")
        }
    }

    /// Re-export the same package SwiftPM built. Reaching the selected post
    /// is an independent obligation even on a known-bad source edit.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["R3_MATRIX"] != nil))
    func isolatedOffers() throws {
        let version = try #require(ProcessInfo.processInfo.environment["R3_MATRIX"])
        try #require(version == "clean" || ticketMutations.contains { $0.0 == version })
        for (root, code) in [("ScopedTicketTrial", 3), ("ScopedReserveTicketTrial", 7)] {
            for stock in 0...2 {
                for capacity in 1...3 {
                    for proposal in 1...6 {
                        do {
                            try isolate(root, code: code, stock: stock, capacity: capacity,
                                        proposal: proposal, version: version)
                        } catch {
                            Issue.record(error, "Unsupported or failed \(version) \(code) \(stock) \(capacity) \(proposal)")
                        }
                    }
                }
            }
        }
    }

    private func isolate(_ root: String, code: Int, stock: Int, capacity: Int, proposal: Int, version: String) throws {
        let module = try export(root, stock: stock, capacity: capacity, scope: (proposal, version))
        let id = "row-\(version)-\(code)-\(stock)-\(capacity)-\(proposal)"
        let amount = (proposal - 1) / 3 + 1
        let ticket = (proposal - 1) % 3
        let key = String(amount) + ["None", "A", "B"][ticket]
        let checks = module.checks
        var safety = Set<TLAName>()
        for invariant in ["startAndHead", "deliveryEnabled", "exactState"] {
            let name = try #require(TLAName(invariant))
            try #require(checks.claims[name] == .invariant)
            safety.insert(name)
        }
        let move = try #require(TLAName("takesOnlyTheHead"))
        try #require(checks.claims[move] == .temporal)
        safety.insert(move)
        let cfg = try checks.selecting(safety, checkDeadlock: false)
        try #require(cfg.contains("PROPERTY \(move.text)"))
        let rootModule = module.identifiers.module.text
        func reached(_ claim: String) throws -> Bool {
            let name = try #require(TLAName(claim))
            guard case .reachable(let probe) = checks.claims[name] else {
                throw MissingGoal(name: claim)
            }
            let selection = try checks.selecting([name], checkDeadlock: false)
            let run = try pinnedTLCRun(modules: [(rootModule, module.tla)],
                                       root: rootModule, cfg: selection, id: id + "-" + claim)
            if run.outcome == .completed {
                try #require(run.output.contains(" 2 distinct states found"), "\(run.output)")
                return false
            }
            try #require(run.outcome == .safetyViolation &&
                         run.output.contains("Invariant \(probe.text) is violated"), "\(run.output)")
            return true
        }
        let posted = try reached("posted" + key)
        try #require(posted)
        let delivered = try reached("delivered" + key)
        let legal = stock >= amount && (ticket == 0 || capacity >= 2)
        let suppressed = legal && ((version == "always" && ticket == 0 && capacity == 1)
            || (version == "twice" && ticket != 0 && capacity == 2))
        let misdirected = legal && version == "misroute" && ticket != 0
        #expect(delivered == (legal && !suppressed))
        let run = try pinnedTLCRun(modules: [(rootModule, module.tla)],
                                   root: rootModule, cfg: cfg, id: id + "-safety")
        var verdict = "held"
        if suppressed || misdirected {
            verdict = misdirected ? "exactState" : "deliveryEnabled"
            try #require(run.outcome == .safetyViolation &&
                         run.output.contains("Invariant \(verdict) is violated"), "\(run.output)")
        } else {
            try #require(run.outcome == .completed, "\(run.output)")
            let count = delivered ? 3 : 2
            #expect(run.output.contains(" \(count) distinct states found"))
        }
        let status = delivered ? "reached" : "notReached"
        print("R3Row\t\(version)\tTLC\t\(code)\t\(stock)\t\(capacity)\t\(proposal)\t\(status)\t\(verdict)")
    }

    private func export(_ name: String, stock: Int, capacity: Int, mutate: Bool = false,
                        scope: (proposal: Int, version: String)? = nil) throws -> ExportedModule {
        let suffix = scope.map { "-" + $0.version } ?? ""
        let sources = packageRoot().appendingPathComponent("Tests/Fixtures/RenamedHolder" + suffix + "/Sources")
        func source(_ path: String) throws -> (file: String, source: String) {
            let url = sources.appendingPathComponent(path)
            return (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let trial = scope == nil ? "TicketTrials.swift" : "ScopedTicketTrials.swift"
        let clients = try ["DoorClient/Inventory.swift", "DoorClient/" + trial].map(source)
        let holder = try source("RelayKit/FIFO.swift")
        var library = holder.source
        if mutate {
            let (_, original, replacement) = ticketMutations[capacity - 1]
            try #require(library.components(separatedBy: original).count == 2)
            library = library.replacingOccurrences(of: original, with: replacement)
        }
        var values = ["stock": String(stock), "capacity": String(capacity)]
        if let scope { values["proposal"] = String(scope.proposal) }
        let result = Gate.check(sources: clients, values: values,
                                libraries: ["RelayKit": [(holder.file, library)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == name })
        return try model.exported()
    }
}
