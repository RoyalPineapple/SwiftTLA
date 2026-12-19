import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EchoChecks {
    package typealias Run = PortCheck<EchoModel.Machine>

    package static var mcEcho: Run {
        get throws {
            .init("MCEcho", configuration: .init(nodes: [.a, .b, .c], initiator: .a, edges: [
                .init(from: .a, to: .b), .init(from: .b, to: .a),
                .init(from: .a, to: .c), .init(from: .c, to: .a),
                .init(from: .b, to: .c), .init(from: .c, to: .b)
            ]), checking: [.TypeOK, .AncestorProperties, .__pcal_assert_0, .__pcal_assert_1])
        }
    }
}
