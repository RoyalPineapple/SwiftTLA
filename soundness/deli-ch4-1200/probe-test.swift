@_spi(Checking) import SwiftTLA
import DeliMenu
import Testing
import Foundation

@Test func probeStates() throws {
    let starts = try Street.Machine.initialMachines(configuration: .init(menu: [.reuben]), copies: ["customers": 2])
    var seen = Set<Street.Machine.Snapshot>()
    var projections = [String: Int]()
    var queue = starts
    for s in starts { seen.insert(s.snapshot) }
    var i = 0
    var lines: [String] = []
    while i < queue.count {
        let m = queue[i]; i += 1
        let p = try m.formalProjection(of: m.snapshot).description
        projections[p, default: 0] += 1
        for (action, next) in try m.successors() {
            if seen.insert(next.snapshot).inserted {
                queue.append(next)
                lines.append("\(i - 1) -> \(queue.count - 1) \(action)")
            }
        }
    }
    print("PROBE snapshots \(seen.count) projections \(projections.count)")
    let out = projections.keys.sorted().joined(separator: "\n====\n")
    try out.write(toFile: "/tmp/swift-projections.txt", atomically: true, encoding: .utf8)
    try lines.joined(separator: "\n").write(toFile: "/tmp/swift-edges.txt", atomically: true, encoding: .utf8)
}
