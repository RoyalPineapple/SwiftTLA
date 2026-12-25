// Written by swifttla-export: every Swift file of this target passed the gate.
import SwiftTLA
extension SwiftTLAGateRecord {
    nonisolated static var _judged_probe_G_LOnce: Swift.Bool { true }
    nonisolated static var _judged_probe_G_LPingT: Swift.Bool { true }
    nonisolated static var _judged_probe_G_Once: Swift.Bool { true }
    nonisolated static var _judged_probe_G_Ping: Swift.Bool { true }
    nonisolated static var _judged_probe_G_PingT: Swift.Bool { true }
    nonisolated static var _judged_probe_M_NNN: Swift.Bool { true }
    nonisolated var _record_probe: [Swift.String] { ["G_LPingT.swift:G_LPingT:b50c4f10e8883280", "G_Ping.swift:G_Ping:4d1da4836c63549f", "G_PingT.swift:G_LOnce:63f5626575323f1b", "G_PingT.swift:G_Once:13b49484931d191e", "G_PingT.swift:G_PingT:ec72bc9308558b3b", "M_NNN.swift:M_NNN:cdc161110d3af6eb"] }
    nonisolated var _symmetry_probe: [Swift.String: SwiftTLA.ValueSymmetryRecord] {
        ["G_LPingT.swift:G_LPingT:b50c4f10e8883280": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("ring")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["done", "mSaid", "m_receive", "poke", "ring", "tick"]),
        "G_Ping.swift:G_Ping:4d1da4836c63549f": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("ring")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["add", "done", "memberSaid", "ms_receive", "poke", "ring"]),
        "G_PingT.swift:G_LOnce:63f5626575323f1b": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("ring")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["done", "mSaid", "m_receive", "poke", "ring", "tick"]),
        "G_PingT.swift:G_Once:13b49484931d191e": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("ring")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["add", "done", "memberSaid", "ms_receive", "poke", "ring", "tick"]),
        "G_PingT.swift:G_PingT:ec72bc9308558b3b": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: []), .init(cases: [.string("ring")], fixed: [0], claims: ["NoQueueOverfill": []], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["add", "done", "memberSaid", "ms_receive", "poke", "ring", "tick"]),
        "M_NNN.swift:M_NNN:cdc161110d3af6eb": .init(enums: [.init(cases: [.string("done")], fixed: [0], claims: [:], choosesAmong: false, isSymmetric: true, settings: [])], texts: ["done", "ring"])]
    }
    package nonisolated var _inputs_probe: [Swift.String: Swift.String] { ["probe/G_LPingT.swift": "60e1133e604fb325a4ebb67da0953cdf78b6bbc718b02c2020dfe346f87d17be", "probe/G_Ping.swift": "dee7f6b5bd1bbd10345bb2560b90509afad82161d6bc59c2c3075b2db4a69cdd", "probe/G_PingT.swift": "55edff00aeda818593b269b0df9e67964fca56922b48ceb84d84e0a6a2a4e697", "probe/M_NNN.swift": "0c391eb778f943e942cb4a948aaa2ae095a1283791cc577189c5aceadb994d0a"] }
}
