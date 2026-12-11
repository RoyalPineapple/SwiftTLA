import Foundation
import MacroGerman
import SwiftTLA
import ToolGermanShared

// The refining model checked against the abstract one, in the baseline (macros, re-declared types,
// `projecting:`) and in the build-tool-plugin build with ONE Node/CacheState/Command (`from:`).
func describe(_ name: String, _ check: () throws -> String) {
    let start = Date()
    do { print(name + ":", try check(), String(format: "(%.1f s)", Date().timeIntervalSince(start))) }
    catch { print(name + ": error:", error) }
}

describe("baseline  MCGermanControl") { "\(try MacroGerman.APGermanControlChecks.mcGermanControl.checkReport(maximumStates: 200_000).description)" }
describe("shared    MCGermanControl") { "\(try ToolGermanShared.APGermanControlChecks.mcGermanControl.checkReport(maximumStates: 200_000).description)" }
describe("baseline  SingleNode") { "\(try MacroGerman.APGermanControlChecks.singleNode.checkReport(maximumStates: 200_000).description)" }
describe("shared    SingleNode") { "\(try ToolGermanShared.APGermanControlChecks.singleNode.checkReport(maximumStates: 200_000).description)" }
// The proof that the types are literally one: the refining and the abstract cache fields have one Swift type.
func valueType<Root, Value>(_ path: KeyPath<Root, Value>) -> Any.Type { Value.self }
let refining = valueType(\ToolGermanShared.APGermanControlModel.State.cache)
let abstract = valueType(\ToolGermanShared.GermanCMPWithMutexModel.State.cache)
print("cache field type:", refining, "| identical in both models:", refining == abstract)
