import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum TransactionalKeyValueStoreChecks {
    package typealias Run = PortCheck<TransactionalKeyValueStoreModel.Machine>

    package static var scenarios: [Run] {
        get throws {
            [
                .init("Small",
                     configuration: .init(keys: [.k1, .k2], values: [.v1, .v2], transactions: [.t1, .t2, .t3]),
                     checking: [.TypeInvariant, .TxLifecycle]),
                .init("Medium",
                     configuration: .init(keys: [.k1, .k2, .k3], values: [.v1, .v2, .v3], transactions: [.t1, .t2]),
                     checking: [.TypeInvariant, .TxLifecycle], symmetry: "transactionSymmetry"),
                .init("Large",
                     configuration: .init(keys: [.k1, .k2, .k3], values: [.v1, .v2], transactions: [.t1, .t2, .t3]),
                     checking: [.TypeInvariant, .TxLifecycle], symmetry: "transactionSymmetry"),
                .init("SingleKey",
                     configuration: .init(keys: [.k2], values: [.v2], transactions: [.t2, .t3]),
                     checking: [.TypeInvariant, .TxLifecycle])
            ]
        }
    }
}
