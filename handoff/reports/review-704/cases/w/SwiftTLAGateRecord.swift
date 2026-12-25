// Written by swifttla-export: every Swift file of this target passed the gate.
import SwiftTLA
extension SwiftTLAGateRecord {
    nonisolated static var _judged_probe_Busy: Swift.Bool { true }
    nonisolated static var _judged_probe_Panel2: Swift.Bool { true }
    nonisolated static var _judged_probe_SayHall: Swift.Bool { true }
    nonisolated static var _judged_probe_SayWalk: Swift.Bool { true }
    nonisolated static var _judged_probe_SoloCounter: Swift.Bool { true }
    nonisolated static var _judged_probe_SoloCycle: Swift.Bool { true }
    nonisolated static var _judged_probe_UpDown: Swift.Bool { true }
    nonisolated static var _judged_probe_WalkHall: Swift.Bool { true }
    nonisolated static var _judged_probe_Walker: Swift.Bool { true }
    nonisolated var _record_probe: [Swift.String] { ["Models.swift:Busy:cac081acf0cdd4b7", "Models.swift:Panel2:c27c6096c3259a94", "Models.swift:SayHall:1ed5b839f4ae6026", "Models.swift:SayWalk:81588f23a6ff24eb", "Models.swift:SoloCounter:4cdc1775a9974074", "Models.swift:SoloCycle:f34350f2c024f841", "Models.swift:UpDown:b2b53be6f8104450", "Models.swift:WalkHall:5d1fcdc35b32062", "Models.swift:Walker:fb51f85536b6fc6b"] }
    nonisolated var _symmetry_probe: [Swift.String: SwiftTLA.ValueSymmetryRecord] {
        ["Models.swift:Busy:cac081acf0cdd4b7": .init(enums: [.init(cases: [.string("drift"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: [])], texts: ["Done", "drift", "flip", "fuel", "moved"]),
        "Models.swift:Panel2:c27c6096c3259a94": .init(enums: [.init(cases: [.string("up"), .string("down"), .string("Done")], fixed: [0, 1, 2], claims: ["neverPressed": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["Done", "down", "press", "u_down", "u_up", "up"]),
        "Models.swift:SayHall:1ed5b839f4ae6026": .init(enums: [.init(cases: [.string("a"), .string("b"), .string("Done")], fixed: [0, 1, 2], claims: [:], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("said")], fixed: [0], claims: [:], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["Done", "a", "b", "press", "said", "w_a", "w_b"]),
        "Models.swift:SayWalk:81588f23a6ff24eb": .init(enums: [.init(cases: [.string("a"), .string("b"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: []), .init(cases: [.string("said")], fixed: [0], claims: [:], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["Done", "a", "b", "said"]),
        "Models.swift:SoloCounter:4cdc1775a9974074": .init(enums: [.init(cases: [.string("advance"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: [])], texts: ["Done", "advance", "poke"]),
        "Models.swift:SoloCycle:f34350f2c024f841": .init(enums: [.init(cases: [.string("up"), .string("down"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: [])], texts: ["Done", "down", "press", "up"]),
        "Models.swift:UpDown:b2b53be6f8104450": .init(enums: [.init(cases: [.string("up"), .string("down"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: [])], texts: ["Done", "down", "up"]),
        "Models.swift:WalkHall:5d1fcdc35b32062": .init(enums: [.init(cases: [.string("a"), .string("b"), .string("Done")], fixed: [0, 1, 2], claims: [:], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["Done", "a", "b", "press", "w_a", "w_b"]),
        "Models.swift:Walker:fb51f85536b6fc6b": .init(enums: [.init(cases: [.string("a"), .string("b"), .string("Done")], fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: [])], texts: ["Done", "a", "b"])]
    }
    package nonisolated var _inputs_probe: [Swift.String: Swift.String] { ["probe/Actor.swift": "67cf7f3cb644470bc30cbb05aa516d0f6b03bd20546930fa67fee511f56d58c3", "probe/Harness.swift": "65caaa84e3abacab3d12d1f462fcd46ed8f7ab973ebcdcde424060bff374fce8", "probe/Models.swift": "7531e4334f2aa8dec390dda26461a4d5fcc84e249aad4f3d60fb4c6ddbfe1819", "probe/Probe.swift": "1005d8b03116ffce5c61cf05d6f9e19283e51b472b9ee2498293114735162cf5"] }
}
