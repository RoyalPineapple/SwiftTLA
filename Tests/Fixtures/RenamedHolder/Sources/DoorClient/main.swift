import SwiftTLA
import SwiftTLAMacros
import RelayKit

@TLAModel
struct Bell {
    private(set) var rang = false

    @Process private mutating func sound() async throws {
        try await ring()
    }

    @Step private mutating func ring() throws {
        rang = true
    }
}

typealias Door = Forwarder<Bell>
public typealias Inbox = SendableInbox<Bool>
let door = Door(receiver: Bell())
precondition(!door.recorded && !door.receiver.rang)

@TLAModel
struct SpareBell {
    private(set) var rang = false
    @Process private mutating func sound() async throws { try await ring() }
    @Step private mutating func ring() throws { rang = true }
}

@TLAModel
public struct LeafSwitch {
    private(set) var on = false

    @TLAName("SwitchOn") @Action mutating func activate() { on = true }
    @Action mutating func clear() { on = false }
}

typealias SwitchOnce = ExchangeOnce<LeafSwitch>
