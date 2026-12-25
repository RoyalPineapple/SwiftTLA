import SwiftTLA
import SwiftTLAMacros

/// Transient wait: a's done makes the handler send to b; b's done is only heard. Any wait for room in b resolves.
@TLAModel
struct L_Drain {
    @Linked var a = M_NNN()
    @Linked var b = M_NNN()
    private(set) var t = false
    private(set) var heard = false
    @Action mutating func tick() { t = !t }
    @Action mutating func pokeA() throws { try $a.send(.ring) }
    @Action mutating func pokeB() throws { try $b.send(.ring) }
    @Outputs(of: \Self.$a)
    private mutating func aSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $b.send(.ring)
        }
    }
    @Outputs(of: \Self.$b)
    private mutating func bSaid(_ output: M_NNN.Output) {
        switch output {
        case .done: heard = true
        }
    }
}
