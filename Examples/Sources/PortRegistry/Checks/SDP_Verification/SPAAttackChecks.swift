import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SPAAttackChecks {
    private typealias Model = SPAAttackModel
    package typealias Run = PortCheck<SPAAttackModel.Machine>

    /// The published MC.cfg: one user and one attacker behind a shared NAT address, under FairSpec. Upstream: safety failure, an attacker link reaches ESTABLISHED.
    /// TLC stops at that first violation; checked one claim at a time, upstream's SvrHidenProperty fails too, in TLC and here.
    package static let mc = Run("MC", configuration: .init(
        client: Model.clientConfig(LoginID: 1, Key: 44, SrcIp: 11), controller: Model.serviceInfo(IP: 12, Port: 8000),
        server: Model.serviceInfo(IP: 22, Port: 80),
        attacker: Model.attackerConfig(SrcIp: 11), matchAny: 65536, userBasePort: 1024, attackerBasePort: 2024, sharesNAT: true,
        unknownAuthID: 65535),
        checking: [.SPASafeLaw, .DataAccessSafeLaw, .SPA_AvailableProperty, .SPA_AntiDosProperty, .UserAccessAvailProperty,
                   .SvrHidenProperty, .FwRuleConsistentProperty, .FwCorrectProperty],
        expectingViolations: [.DataAccessSafeLaw, .SvrHidenProperty], deadlock: nil)
}
