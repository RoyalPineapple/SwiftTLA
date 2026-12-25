import SwiftTLA
import SwiftTLATesting

let which = CommandLine.arguments.dropFirst().first ?? ""
switch which {
case "L_PingT": SwiftTLATesting._runCheckInChild(named: "L_PingT", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_PingT.Machine.initialMachines() }
case "L_Ping": SwiftTLATesting._runCheckInChild(named: "L_Ping", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_Ping.Machine.initialMachines() }
case "L_Drain": SwiftTLATesting._runCheckInChild(named: "L_Drain", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_Drain.Machine.initialMachines() }
case "L_Tri": SwiftTLATesting._runCheckInChild(named: "L_Tri", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_Tri.Machine.initialMachines() }
case "L_Starve3": SwiftTLATesting._runCheckInChild(named: "L_Starve3", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_Starve3.Machine.initialMachines() }
case "L_Cond": SwiftTLATesting._runCheckInChild(named: "L_Cond", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_Cond.Machine.initialMachines() }
case "L_BusyOnce": SwiftTLATesting._runCheckInChild(named: "L_BusyOnce", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_BusyOnce.Machine.initialMachines() }
case "L_BusyForever": SwiftTLATesting._runCheckInChild(named: "L_BusyForever", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_BusyForever.Machine.initialMachines() }
case "L_Await": SwiftTLATesting._runCheckInChild(named: "L_Await", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_Await.Machine.initialMachines() }
case "O_PingT": SwiftTLATesting._runCheckInChild(named: "O_PingT", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try O_PingT.Machine.initialMachines() }
case "C_PingT": SwiftTLATesting._runCheckInChild(named: "C_PingT", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_PingT.Machine.initialMachines(copies: ["ms": 2]) }
case "C_Ping": SwiftTLATesting._runCheckInChild(named: "C_Ping", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_Ping.Machine.initialMachines(copies: ["ms": 2]) }
case "C_Drain": SwiftTLATesting._runCheckInChild(named: "C_Drain", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_Drain.Machine.initialMachines(copies: ["xs": 1, "ys": 1]) }
case "C_Tri": SwiftTLATesting._runCheckInChild(named: "C_Tri", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_Tri.Machine.initialMachines(copies: ["xs": 1, "ys": 1, "zs": 1]) }
case "C_Target": SwiftTLATesting._runCheckInChild(named: "C_Target", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_Target.Machine.initialMachines(copies: ["ms": 1, "ys": 1]) }
case "C_Cond": SwiftTLATesting._runCheckInChild(named: "C_Cond", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_Cond.Machine.initialMachines(copies: ["ms": 2]) }
case "C_BusyOnce": SwiftTLATesting._runCheckInChild(named: "C_BusyOnce", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_BusyOnce.Machine.initialMachines(copies: ["ms": 1]) }
case "C_BusyForever": SwiftTLATesting._runCheckInChild(named: "C_BusyForever", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_BusyForever.Machine.initialMachines(copies: ["ms": 1]) }
case "C_Remove": SwiftTLATesting._runCheckInChild(named: "C_Remove", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_Remove.Machine.initialMachines(copies: ["ms": 2]) }
case "O_CPingT": SwiftTLATesting._runCheckInChild(named: "O_CPingT", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try O_CPingT.Machine.initialMachines(copies: ["p.ms": 2]) }
case "L_PingOnce": SwiftTLATesting._runCheckInChild(named: "L_PingOnce", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try L_PingOnce.Machine.initialMachines() }
case "C_PingOnce": SwiftTLATesting._runCheckInChild(named: "C_PingOnce", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000) { try C_PingOnce.Machine.initialMachines(copies: ["ms": 2]) }
default: print("unknown \(which)")
}
