import SwiftTLA
import SwiftTLAMacros

/// Attack ZSelfAlias: copy of self, insert, assign back
/// Linked copies. addA inserts a copy built with svc; addB is written to insert one built with svc2. If addB's copy
/// asked svc2, no copy reports false.
@TLAModel
struct ZSelfAlias {
    @Linked var svc = OnceSvcC()
    @Linked var svc2 = OnceSvcC()
    @Linked var ms: [MemberID<AskerL>: AskerL] = [:]
    private(set) var usedA = false
    private(set) var usedB = false
    private(set) var falses = 0
    @Fair @Action mutating func addA(_ id: MemberID<AskerL>) throws {
        try #when($ms[id] == nil && !usedA)
        $ms.insert(AskerL(svc: \Self.$svc), forKey: id)
        usedA = true
    }
    @Fair @Action mutating func addB(_ id: MemberID<AskerL>) throws {
        try #when($ms[id] == nil && !usedB)
        var me = self
         me.$ms.insert(AskerL(svc: \Self.$svc2), forKey: id)
         self = me
        usedB = true
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: AskerL.Output, from id: MemberID<AskerL>) {
        switch output { case .done(let answer): if !answer { falses += 1 } }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: OnceSvcC.Output) { switch output { case .pong: break } }
    @Outputs(of: \Self.$svc2)
    private mutating func svc2Said(_ output: OnceSvcC.Output) { switch output { case .pong: break } }
    @Invariant var noFalse: Bool { falses == 0 }
}
