import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum VoucherLifeCycleChecks {
    package typealias Run = PortCheck<VoucherLifeCycleModel.Machine>

    package static let published = run("published", .init(vouchers: [.v1, .v2, .v3]))
    package static let oneVoucher = run("OneVoucher", .init(vouchers: [.v2]))
    package static let scenarios = [published, oneVoucher]

    private static func run(_ name: String, _ configuration: VoucherLifeCycleModel.Machine.Configuration) -> Run {
        .init(name, configuration: configuration, checking: [.VTypeOK, .VConsistent], deadlock: nil)
    }
}
