import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum KeyValueStoreChecks {
    package typealias Run = PortCheck<KeyValueStoreModel.Machine>

    package static let published = Run("published",
        configuration: .init(keys: [.a, .b, .c], values: [.x, .y, .z], noResult: .nilValue, missingValue: .missing),
        checking: [.TypeOK])
    package static let singleKey = Run("SingleKey",
        configuration: .init(keys: [.c], values: [.z], noResult: .nilValue, missingValue: .missing),
        checking: [.TypeOK])
}
