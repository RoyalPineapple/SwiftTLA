import SwiftTLA

/// How the next step of a random run is chosen.
enum Picker: String, CaseIterable {
    /// Every enabled step is equally likely.
    case uniform
    /// Each run switches off a random half of the step kinds, so rare mixes of steps get whole runs to themselves.
    case swarm
    /// Steps into states this session has seen less often are more likely.
    case steered
    /// Steps that give a field a value this session has seen less often are more likely: novelty of each field's
    /// value, not of the whole state, so a rare combination inside one field (two Reubens in the window) stands out.
    case fields
}

/// A small deterministic random source, so a run can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct Finding<Machine: StateMachine> {
    let claims: [Machine.Property]
    /// The steps from the start, and the state each one reached.
    let steps: [(action: Machine.Action, state: Machine.Snapshot)]
    let start: Machine
    let run: Int
}

struct RandomRunReport<Machine: StateMachine> {
    var runs = 0
    var steps = 0
    var seconds = 0.0
    var distinctStates = 0
    var stepKindsTaken: [String: Int] = [:]
    var finding: Finding<Machine>?
}

/// The kind of a step: its name without its arguments.
func stepKind<Action>(_ action: Action) -> String {
    let text = String(describing: action)
    return String(text.prefix { $0 != "(" })
}

/// Random runs through a model, prototype. It drives the checker's successor function, the same one a complete check
/// uses, so a finding here is a real behavior of the model.
struct RandomRuns<Machine: StateMachine> {
    let starts: [Machine]
    let claims: Set<Machine.Property>
    let picker: Picker
    let seed: UInt64
    let maximumDepth: Int

    func run(budgetSeconds: Double, maximumRuns: Int = .max) throws -> RandomRunReport<Machine> {
        var report = RandomRunReport<Machine>()
        var visits: [Int: Int] = [:]
        var fieldValues: [String: Int] = [:]
        let clock = ContinuousClock()
        let began = clock.now
        func elapsed() -> Double {
            let d = clock.now - began
            return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        }
        func key(_ snapshot: Machine.Snapshot) -> Int {
            var hasher = Hasher()
            snapshot.hash(into: &hasher)
            return hasher.finalize()
        }
        while report.runs < maximumRuns && elapsed() < budgetSeconds {
            let runIndex = report.runs
            report.runs += 1
            // One generator per run: run k of seed s is the same run every time.
            var random = SplitMix64(seed: seed &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(runIndex))
            let start = starts[Int.random(in: 0..<starts.count, using: &random)]
            var machine = start
            visits[key(machine.snapshot), default: 0] += 1
            var steps: [(action: Machine.Action, state: Machine.Snapshot)] = []
            var switchedOn: [String: Bool] = [:]
            for depth in 1...maximumDepth {
                let candidates = try machine.successors()
                if candidates.isEmpty { break }
                let pick: Int
                switch picker {
                case .uniform:
                    pick = Int.random(in: 0..<candidates.count, using: &random)
                case .swarm:
                    // Each step kind is switched on or off with even odds the first time the run meets it. When
                    // every enabled step is off, the run takes any of them rather than stop.
                    var allowed: [Int] = []
                    for (index, candidate) in candidates.enumerated() {
                        let kind = stepKind(candidate.action)
                        if switchedOn[kind] == nil { switchedOn[kind] = Bool.random(using: &random) }
                        if switchedOn[kind] == true { allowed.append(index) }
                    }
                    pick = allowed.isEmpty ? Int.random(in: 0..<candidates.count, using: &random)
                        : allowed[Int.random(in: 0..<allowed.count, using: &random)]
                case .steered:
                    // Weight 1 / (1 + visits)^2: a state never seen is four times as likely as one seen once.
                    let weights = candidates.map { candidate -> Double in
                        let seen = Double(visits[key(candidate.machine.snapshot)] ?? 0)
                        return 1 / ((1 + seen) * (1 + seen))
                    }
                    let total = weights.reduce(0, +)
                    var target = Double.random(in: 0..<total, using: &random)
                    var chosen = weights.count - 1
                    for (index, weight) in weights.enumerated() {
                        if target < weight { chosen = index; break }
                        target -= weight
                    }
                    pick = chosen
                case .fields:
                    let scores = try candidates.map { candidate -> Double in
                        try candidate.machine.describeFieldsForReport(candidate.machine.snapshot).reduce(0.0) { sum, field in
                            let seen = Double(fieldValues[field.name + "=" + field.value] ?? 0)
                            return sum + 1 / (1 + seen)
                        }
                    }
                    // The rarest candidate wins half the time; otherwise any candidate, so runs still spread.
                    if Bool.random(using: &random), let best = scores.indices.max(by: { scores[$0] < scores[$1] }) {
                        pick = best
                    } else {
                        pick = Int.random(in: 0..<candidates.count, using: &random)
                    }
                }
                let (action, next) = candidates[pick]
                if picker == .fields {
                    for field in try next.describeFieldsForReport(next.snapshot) { fieldValues[field.name + "=" + field.value, default: 0] += 1 }
                }
                machine = next
                report.steps += 1
                report.stepKindsTaken[stepKind(action), default: 0] += 1
                steps.append((action, machine.snapshot))
                visits[key(machine.snapshot), default: 0] += 1
                let broken = try machine.violatedInvariants(checking: claims, atLevel: depth + 1)
                if !broken.isEmpty {
                    report.finding = Finding(claims: broken, steps: steps, start: start, run: runIndex)
                    report.seconds = elapsed()
                    report.distinctStates = visits.count
                    return report
                }
            }
        }
        report.seconds = elapsed()
        report.distinctStates = visits.count
        return report
    }
}

extension StateMachine {
    /// The successors of one action: much cheaper than every successor when replaying a recorded step.
    func successors(taking action: Action) throws -> [(action: Action, machine: Self)] {
        var context = CheckingContext(registers: try initialCheckingRegisters())
        return try successors(for: action, checking: &context).map { (action, $0) }
    }
}

/// Shortens a finding. Every candidate is replayed on the model, and kept only when it still breaks the same claim,
/// so the short trace is as real as the long one.
struct Shortener<Machine: StateMachine> {
    let claims: Set<Machine.Property>
    var replays = 0

    init(claims: Set<Machine.Property>) { self.claims = claims }

    /// Replays the steps from the start. Nil when a step is not enabled where it is taken, or no claim breaks.
    /// When an action has several successors, the one with the recorded state is taken if it is there, else the first.
    mutating func replay(_ steps: [(action: Machine.Action, state: Machine.Snapshot)], from start: Machine,
                         breaking wanted: Set<Machine.Property>) throws -> [(action: Machine.Action, state: Machine.Snapshot)]? {
        replays += 1
        var machine = start
        var taken: [(action: Machine.Action, state: Machine.Snapshot)] = []
        for step in steps {
            let depth = taken.count
            let matching = try machine.successors(taking: step.action)
            // A step that is no longer enabled is skipped: dropping an order also drops the deliveries it caused.
            guard let next = matching.first(where: { $0.machine.snapshot == step.state }) ?? matching.first else { continue }
            machine = next.machine
            taken.append((step.action, machine.snapshot))
            let broken = try machine.violatedInvariants(checking: claims, atLevel: depth + 2)
            if !Set(broken).isDisjoint(with: wanted) { return taken }
        }
        return nil
    }

    mutating func shorten(_ finding: Finding<Machine>) throws -> [(action: Machine.Action, state: Machine.Snapshot)] {
        let wanted = Set(finding.claims)
        var steps = finding.steps
        // 1. Cut loops: a run that comes back to a state it was in can skip what it did in between.
        var changed = true
        while changed {
            changed = false
            var firstSeen: [Machine.Snapshot: Int] = [finding.start.snapshot: -1]
            for (index, step) in steps.enumerated() {
                if let earlier = firstSeen[step.state] {
                    steps.removeSubrange((earlier + 1)...index)
                    changed = true
                    break
                }
                firstSeen[step.state] = index
            }
        }
        // 2. Delta debugging: drop chunks, halving the chunk size, while the shorter run still breaks the claim.
        var chunk = max(1, steps.count / 2)
        while chunk >= 1 {
            var start = 0
            var removedAny = false
            while start < steps.count {
                var candidate = steps
                candidate.removeSubrange(start..<min(start + chunk, steps.count))
                if let kept = try replay(candidate, from: finding.start, breaking: wanted), kept.count < steps.count {
                    steps = kept
                    removedAny = true
                } else {
                    start += chunk
                }
            }
            if !removedAny { chunk /= 2 }
        }
        // 3. Short searches along the run: from each state on it, a breadth-first search of at most `nearBudget`
        //    states looks for a shorter way to break the claim. The first state is the start, so a small model
        //    gets its shortest trace.
        if nearBudget > 0 { steps = try searchNear(steps, from: finding.start, breaking: wanted) }
        return steps
    }

    var nearBudget = 300

    private mutating func searchNear(_ found: [(action: Machine.Action, state: Machine.Snapshot)], from start: Machine,
                                     breaking wanted: Set<Machine.Property>) throws -> [(action: Machine.Action, state: Machine.Snapshot)] {
        var steps = found
        var position = 0
        while position < steps.count {
            // The machine at `position` steps along the run.
            guard let prefix = position == 0 ? [] : try replayExact(Array(steps[..<position]), from: start) else { break }
            let machine = prefix.last ?? start
            let room = steps.count - position - 1
            if room <= 0 { break }
            // Breadth-first, at most `room` steps deep, so anything found is shorter than what is left of the run.
            var parents: [Machine.Snapshot: (Machine.Snapshot, Machine.Action)] = [:]
            var seen: Set<Machine.Snapshot> = [machine.snapshot]
            var level = [machine]
            var depth = 0
            var hit: Machine?
            search: while !level.isEmpty && depth < room && seen.count < nearBudget {
                var next: [Machine] = []
                for current in level {
                    for (action, successor) in try current.successors() where seen.insert(successor.snapshot).inserted {
                        parents[successor.snapshot] = (current.snapshot, action)
                        let broken = try successor.violatedInvariants(checking: claims, atLevel: position + depth + 2)
                        if !Set(broken).isDisjoint(with: wanted) { hit = successor; break search }
                        next.append(successor)
                    }
                }
                level = next
                depth += 1
            }
            if let hit {
                var tail: [(action: Machine.Action, state: Machine.Snapshot)] = []
                var at = hit.snapshot
                while at != machine.snapshot, let (parent, action) = parents[at] {
                    tail.append((action, at))
                    at = parent
                }
                steps = Array(steps[..<position]) + tail.reversed()
            }
            position += 1
        }
        return steps
    }

    /// The machines a run passes through, taking each recorded state exactly. Nil if a step does not replay.
    private func replayExact(_ steps: [(action: Machine.Action, state: Machine.Snapshot)], from start: Machine) throws -> [Machine]? {
        var machine = start
        var machines: [Machine] = []
        for step in steps {
            guard let next = try machine.successors(taking: step.action).first(where: { $0.machine.snapshot == step.state })
            else { return nil }
            machine = next.machine
            machines.append(machine)
        }
        return machines
    }
}
