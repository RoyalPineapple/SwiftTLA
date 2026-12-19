import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum VoucherRedeemChecks {
    package typealias Run = PortCheck<VoucherRedeemModel.Machine>

    package static let published = Run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], collectors: [.collector1, .collector2, .collector3]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)

    package static let singleVoucher = Run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], collectors: [.collector1]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)
}
