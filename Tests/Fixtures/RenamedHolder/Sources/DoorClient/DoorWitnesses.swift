import RelayKit
import SwiftTLA
import SwiftTLAMacros

/// Observe the imported holder without adding any inputs or steps.
@TLAModel
struct DoorWitnesses {
    @Owned private(set) var door = Door(receiver: Bell())

    @Reachable var markedFirst: Bool { door.recorded && !door.receiver.rang }
    @Reachable var rangFirst: Bool { !door.recorded && door.receiver.rang }
}
