import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum RandomAccessFileChecks {
    package static var fileContract: PortCheck<RandomAccessFileModel.Machine> {
        get throws {
            .init("FileContract",
                configuration: .init(maxOffset: 3, symbols: [.a, .b]), checking: [.TypeOK])
        }
    }
}
