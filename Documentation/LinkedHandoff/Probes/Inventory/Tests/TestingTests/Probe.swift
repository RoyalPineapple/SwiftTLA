@testable import SwiftTLA
import Testing

@Test func probeSharedStore() throws {
    typealias M = Store.Machine
    print("PROBE init", M.capacities)
    let root = try M.makeMachine()
    print("PROBE initialized",root.snapshot)
    var seen = Set<SystemSnapshot>()
    func walk(_ m: M,_ path:[String]) throws {
        if !seen.insert(m.snapshot).inserted { return }
        print("PROBE load",path)
        _ = try m._systemModel()
        print("PROBE invariants",path)
        _ = try m.violatedInvariants(checking:Set(M.Property.allCases),atLevel:path.count+1)
        print("PROBE reached",path)
        _ = try m.matchedReachabilityProperties(checking:Set(M.Property.allCases))
        var context = CheckingContext(registers:M.CheckingRegisters())
        print("PROBE steps",path,m.snapshot.queues)
        let steps = try m.steps(checking:&context)
        for step in steps {
            let p = path + [String(describing: step.action)]
            print("PROBE trace",p)
            let turn = try step.machine._recordedTurn(step.action, from:m.snapshot,to:step.machine.snapshot)
            print("PROBE result",String(describing:turn))
            try walk(step.machine,p)
        }
    }
    try walk(root,[])
    print("PROBE states",seen.count)
}
