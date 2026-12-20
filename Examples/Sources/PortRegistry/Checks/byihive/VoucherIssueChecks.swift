import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum VoucherIssueChecks {
    package typealias Run = PortCheck<VoucherIssueModel.Machine>

    package static let published = Run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], issuers: [.issuer1, .issuer2, .issuer3]),
        checking: [.VTPTypeOK, .VTPConsistent, .VSpec], deadlock: nil)

    package static let singleVoucher = Run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], issuers: [.issuer1]),
        checking: [.VTPTypeOK, .VTPConsistent, .VSpec], deadlock: nil)
}
