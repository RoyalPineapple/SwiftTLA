import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum BufferedRandomAccessFileChecks {
    package typealias Run = PortCheck<BufferedRandomAccessFileModel.Machine>

    package static var bufferedFile: Run {
        get throws {
            .init("BufferedFile",
                configuration: .init(maxOffset: 3, bufferSize: 2, symbols: [.a, .b]),
                checking: [.TypeOK, .Inv1, .Inv3, .Inv4, .Inv5, .Safety], symmetry: "symbolSymmetry")
        }
    }
}
