import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BoundedBTreeChecks {
    package typealias Run = PortCheck<BoundedBTree.Machine>

    package static let upstream = Run("Upstream",
        configuration: .init(maxKey: 4, maxNode: 8, capacity: 2, values: [.x, .y, .z]),
        checking: [.TypeOk, .InnersMustHaveLast, .LeavesCantHaveLast, .KeyOrderPreserved, .KeysInLeavesAreUnique, .FreeNodesRemain])
}
