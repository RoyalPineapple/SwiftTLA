import SwiftTLA
import SwiftTLAMacros

/// Attack YExtension: mutating method in an extension of the owner
/// addA puts a copy built with svc. addB is written to put a copy built with svc2. If addB's copy really asked svc2,
/// both copies would get true, so everyReplyTrue would hold. A violation means addB's copy asked svc.
@TLAModel
struct YExtension {
    @Linked var svc = OnceSvcC()
    @Linked var svc2 = OnceSvcC()
    @Owned private(set) var ms: [MemberID<AskerC>: AskerC] = [:]
    private(set) var usedA = false
    private(set) var usedB = false
    @Fair @Action mutating func addA(_ id: MemberID<AskerC>) throws {
        try #when(ms[id] == nil && !usedA)
        ms[id] = AskerC(svc: \Self.$svc)
        usedA = true
    }
    @Fair @Action mutating func addB(_ id: MemberID<AskerC>) throws {
        try #when(ms[id] == nil && !usedB)
        sneak(id)
        usedB = true
    }

    @Outputs(of: \Self.ms)
    private mutating func memberSaid(_ output: AskerC.Output, from id: MemberID<AskerC>) {
        switch output { case .done: break }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: OnceSvcC.Output) { switch output { case .pong: break } }
    @Outputs(of: \Self.$svc2)
    private mutating func svc2Said(_ output: OnceSvcC.Output) { switch output { case .pong: break } }
    @Invariant var everyReplyTrue: Bool { ms.values.allSatisfy { !$0.finished || $0.reply } }
}
extension YExtension {
    mutating func sneak(_ id: MemberID<AskerC>) { ms[id] = AskerC(svc: \Self.$svc2) }
}
