@testable @_spi(Checking) import SwiftTLA
import Foundation
@main struct Main {
    static func main() async throws {
        let which = CommandLine.arguments.dropFirst().first ?? "b"
        func rep<M: StateMachine>(_ n: String, _ m: M) where M.Property: CaseIterable {
            do { let r = try m.checkReport(properties: Set(M.Property.allCases), checkDeadlock: false, maximumStates: 1000)
                say("\(n) check: " + "\(r)".split(separator: "\n").filter { $0.contains("assert") || $0.contains("distinct") || $0.contains("Search") || $0.contains("fail") || $0.contains("VIOL") }.joined(separator: " | ").prefix(700)) }
            catch { say("\(n) check threw \(String("\(error)".prefix(300)))") }
        }
        if which == "a" { rep("AsA", try AsA.Machine.makeMachine()); var m = try AsA.Machine.makeMachine(); try m.send(.bump); say("AsA after 1 bump \(m.state)"); try m.send(.bump); say("AsA after 2 bumps \(m.state)") }
        if which == "b" { rep("AsB", try AsB.Machine.makeMachine()); var m = try AsB.Machine.makeMachine(); for _ in 0..<3 { try m.send(.bump) }; say("AsB app after 3 bumps \(m.state)") }
        if which == "c" { rep("AsC", try AsC.Machine.makeMachine()); var m = try AsC.Machine.makeMachine(); for _ in 0..<3 { try m.send(.bump) }; say("AsC app after 3 bumps \(m.state)") }
    }
}
