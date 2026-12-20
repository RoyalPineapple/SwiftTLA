import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EchoChecks {
    package typealias Run = PortCheck<EchoModel.Machine>

    package static var mcEcho: Run {
        get throws {
            .init("MCEcho", configuration: .init(nodes: [.a, .b, .c], initiator: .a, edges: [
                .directed(from: .a, to: .b), .directed(from: .b, to: .a),
                .directed(from: .a, to: .c), .directed(from: .c, to: .a),
                .directed(from: .b, to: .c), .directed(from: .c, to: .b)
            ]), checking: [.TypeOK, .AncestorProperties, .__pcal_assert_0, .__pcal_assert_1])
        }
    }
}
