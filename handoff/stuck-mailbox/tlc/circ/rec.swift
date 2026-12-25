// Written by swifttla-export: every Swift file of this target passed the gate.
import SwiftTLA
extension SwiftTLAGateRecord {
    nonisolated static var _judged_probe_C_Circ: Swift.Bool { true }
    nonisolated static var _judged_probe_M_Br: Swift.Bool { true }
    nonisolated static var _judged_probe_M_Echo: Swift.Bool { true }
    nonisolated static var _judged_probe_M_Sink: Swift.Bool { true }
    nonisolated var _record_probe: [Swift.String] { ["C_Circ.swift:C_Circ:ae1629e181ba85f", "Members.swift:M_Br:a775e518988b89a7", "Members.swift:M_Echo:e15d9bc9ae6f344e", "Members.swift:M_Sink:435bea99d3a55ce7"] }
    nonisolated var _symmetry_probe: [Swift.String: SwiftTLA.ValueSymmetryRecord] {
        ["C_Circ.swift:C_Circ:ae1629e181ba85f": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("ring")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["done", "mSaid", "m_receive", "poke", "ring"]),
        "Members.swift:M_Br:a775e518988b89a7": .init(enums: [.init(cases: [.string("step"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: []), .init(cases: [.string("done")], fixed: [0], claims: [:], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["Done", "done", "ring", "step"]),
        "Members.swift:M_Echo:e15d9bc9ae6f344e": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: [:], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["done", "ring"]),
        "Members.swift:M_Sink:435bea99d3a55ce7": .init(enums: [], texts: ["ring"])]
    }
    package nonisolated var _inputs_probe: [Swift.String: Swift.String] { ["probe/C_Circ.swift": "e87ed14cdd439d360393f2b54715dcf5b6438a737f8ec382ba68ffbacce51cec", "probe/Members.swift": "73aad497bfeec10db2c3a8b0014850298aaaaa0e64904af0a8041bd177b23947"] }
}
