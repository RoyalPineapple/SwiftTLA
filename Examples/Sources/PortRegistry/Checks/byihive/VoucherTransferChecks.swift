import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum VoucherTransferChecks {
    package typealias Run = PortCheck<VoucherTransferModel.Machine>

    package static let published = Run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], sourceHolders: [.src1, .src2, .src3], destinationHolders: [.dst1, .dst2, .dst3]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)

    package static let singleVoucher = Run("SingleVoucher",
        configuration: .init(vouchers: [.v1], sourceHolders: [.src1], destinationHolders: [.dst1]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)
}
