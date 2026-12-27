/// One authored binding per arrival or explicit move. Keep the two reading banks separate even
/// when the snapshots happen to compare equal. The host supplies declaration identity, never
/// a source string or a closure's address. Nothing here outlives the observed occurrence.
package final class FiniteOccurrence: Sendable {
    package enum Phase: Equatable, Sendable { case root, arrival, move }
    @TaskLocal package static var current: (occurrence: FiniteOccurrence, phase: Phase)?
    private let destination = Locked<[ObjectIdentifier: TemporalCondition<Bool>]>([:])
    private let transition = Locked<[ObjectIdentifier: TemporalCondition<Bool>]>([:])

    package init() {}

    package func condition(
        for key: ObjectIdentifier, phase: Phase, reading: () throws -> TemporalCondition<Bool>
    ) rethrows -> TemporalCondition<Bool> {
        let bank = phase == .move ? transition : destination
        if let answer = bank.withLock({ $0[key] }) { return answer }
        let answer = try reading()
        bank.withLock { $0[key] = answer }
        return answer
    }
}
