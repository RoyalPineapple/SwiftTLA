import SplitShared
import SwiftTLA
import SwiftTLATesting
import Testing

// How many reachable states come only from what the library adds (mailboxes, output slots, process positions,
// awaited answers) and not from the author's own stored properties, and whether each such field ever changes what can
// happen next. See Overhead.swift for the measure; the result is written up in state-overhead.md.

/// The stored properties the authors wrote, as the formal export ends their names.
let authorFields: Set<String> = [
    // composition shapes (scripts/composition-shapes.py)
    "rung", "heard", "sent", "sentIDs", "innerHeard", "rang", "pinged", "asked", "ponged", "got", "reply",
    // small deli
    "called", "stopsMade", "rail", "grill", "onHand", "vanCalled", "rack", "toGoWindow",
    // bank vault
    "pending", "tens", "twenties", "waiting", "counter",
    // thermostat
    "target", "cycle", "burning", "warmth", "mode", "fan",
]

func measure<M: StateMachine>(_ name: String, _ initial: [M]) throws {
    let space = try explore(initial)
    let report = SystemReport(name: name, space: space, authorFields: Set(authorFields.map { $0.lowercased() }))
    print(report.lines().joined(separator: "\n"))
}

func shape<M: StateMachine>(_ name: String, _ initial: () throws -> [M]) {
    do { try measure(name, try initial()) } catch { print("SYSTEM \(name): not measured: \(error)") }
}

@Test func compositionShapes() throws {
    shape("T_O1_NNN") { try T_O1_NNN.Machine.initialMachines() }
    shape("T_OC_NNN") { try T_OC_NNN.Machine.initialMachines(copies: ["ms": 2]) }
    shape("T_L1_NNN") { try T_L1_NNN.Machine.initialMachines() }
    shape("T_LC_NNN") { try T_LC_NNN.Machine.initialMachines(copies: ["ms": 2]) }
    shape("T_O1_PNN") { try T_O1_PNN.Machine.initialMachines() }
    shape("T_L1_PNN") { try T_L1_PNN.Machine.initialMachines() }
    shape("T_LC_PNN") { try T_LC_PNN.Machine.initialMachines(copies: ["ms": 2]) }
    shape("T_O1_NON") { try T_O1_NON.Machine.initialMachines() }
    shape("T_O1_NLN") { try T_O1_NLN.Machine.initialMachines() }
    shape("T_L1_NLN") { try T_L1_NLN.Machine.initialMachines() }
    shape("T_L1_NNS") { try T_L1_NNS.Machine.initialMachines() }
    shape("T_O1_PNA") { try T_O1_PNA.Machine.initialMachines() }
    shape("T_L1_PNA") { try T_L1_PNA.Machine.initialMachines() }
    shape("WO_L1_PNN") { try WO_L1_PNN.Machine.initialMachines() }
    shape("WL_L1_NNN") { try WL_L1_NNN.Machine.initialMachines() }
    shape("AW_NNN") { try AW_NNN.Machine.initialMachines() }
    shape("AW_PNN") { try AW_PNN.Machine.initialMachines() }
}

@Test func smallDeli() throws { try measure("Deli", try Deli.Machine.initialMachines()) }
@Test func bankVault() throws { try measure("Teller", try Teller.Machine.initialMachines()) }
@Test func thermostat() throws { try measure("Thermostat", try Thermostat.Machine.initialMachines()) }

/// The checker's own count, to hold the search above to it.
@Test func checkerCounts() async throws {
    func states(_ report: Any) -> String {
        "\(report)".split(separator: "\n").filter { $0.contains("Distinct states") }.joined(separator: " / ")
    }
    print("CHECK T_L1_PNA: " + states(try await #check(T_L1_PNA.self)))
    print("CHECK WL_L1_NNN: " + states(try await #check(WL_L1_NNN.self)))
    print("CHECK Teller: " + states(try await #check(Teller.self)))
    print("CHECK Thermostat: " + states(try await #check(Thermostat.self)))
    print("CHECK Deli: " + states(try await #check(Deli.self)))
}
