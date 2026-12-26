import Foundation
import SwiftTLA
import SwiftTLAMacros

// RANDOMFAIR=<dir>: random graphs with unfair, weak, strong and per-target weak steps, through the composed Checker
// over the author's struct. Graphs and TLC's answers come from project files `fairness/random` (gen.py, tlc.sh); this
// prints one line per graph and claim in the same form as TLC's `tlc.txt`.

/// A walk over up to four places. Each step names where it goes; the graph says which steps exist. `u` is unfair,
/// `w` weakly fair, `s` strongly fair, `e` weakly fair for each place it goes to. The whole model is weakly fair.
@Fair
@TLAModel
struct RandomFairNext {
    let uEdges: [[Bool]]
    let wEdges: [[Bool]]
    let sEdges: [[Bool]]
    let eEdges: [[Bool]]
    let p: [Bool]
    let q: [Bool]
    private(set) var at = 0

    init(uEdges: [[Bool]], wEdges: [[Bool]], sEdges: [[Bool]], eEdges: [[Bool]], p: [Bool], q: [Bool]) {
        self.uEdges = uEdges
        self.wEdges = wEdges
        self.sEdges = sEdges
        self.eEdges = eEdges
        self.p = p
        self.q = q
    }

    @Action mutating func u(@In(0...3) to place: Int) throws {
        try #when(uEdges[at][place])
        at = place
    }

    @Fair @Action mutating func w(@In(0...3) to place: Int) throws {
        try #when(wEdges[at][place])
        at = place
    }

    @Fair(.strong) @Action mutating func s(@In(0...3) to place: Int) throws {
        try #when(sEdges[at][place])
        at = place
    }

    @Fair(.each) @Action mutating func e(@In(0...3) to place: Int) throws {
        try #when(eEdges[at][place])
        at = place
    }

    var inQ: Bool { q[at] }
    @Eventually var eventually: Bool { p[at] }
    @AlwaysEventually var alwaysEventually: Bool { p[at] }
    @EventuallyAlways var eventuallyAlways: Bool { p[at] }
    @LeadsTo(from: \Self.inQ) var leadsTo: Bool { p[at] }
}

/// `RandomFairNext` without the whole model's weak fairness.
@TLAModel
struct RandomFairPlain {
    let uEdges: [[Bool]]
    let wEdges: [[Bool]]
    let sEdges: [[Bool]]
    let eEdges: [[Bool]]
    let p: [Bool]
    let q: [Bool]
    private(set) var at = 0

    init(uEdges: [[Bool]], wEdges: [[Bool]], sEdges: [[Bool]], eEdges: [[Bool]], p: [Bool], q: [Bool]) {
        self.uEdges = uEdges
        self.wEdges = wEdges
        self.sEdges = sEdges
        self.eEdges = eEdges
        self.p = p
        self.q = q
    }

    @Action mutating func u(@In(0...3) to place: Int) throws {
        try #when(uEdges[at][place])
        at = place
    }

    @Fair @Action mutating func w(@In(0...3) to place: Int) throws {
        try #when(wEdges[at][place])
        at = place
    }

    @Fair(.strong) @Action mutating func s(@In(0...3) to place: Int) throws {
        try #when(sEdges[at][place])
        at = place
    }

    @Fair(.each) @Action mutating func e(@In(0...3) to place: Int) throws {
        try #when(eEdges[at][place])
        at = place
    }

    var inQ: Bool { q[at] }
    @Eventually var eventually: Bool { p[at] }
    @AlwaysEventually var alwaysEventually: Bool { p[at] }
    @EventuallyAlways var eventuallyAlways: Bool { p[at] }
    @LeadsTo(from: \Self.inQ) var leadsTo: Bool { p[at] }
}

enum RandomFairRun {
    static let directory = ProcessInfo.processInfo.environment["RANDOMFAIR"]

    static func matrix(_ lists: [[Int]]) -> [[Bool]] {
        (0..<4).map { from in (0..<4).map { to in from < lists.count && lists[from].contains(to) } }
    }

    static func places(_ list: [Int]) -> [Bool] { (0..<4).map(list.contains) }

    static func run(_ directory: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: directory + "/graphs.json"))
        let graphs = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        var lines: [String] = []
        for (index, graph) in graphs.enumerated() {
            let edges = graph["edges"] as! [String: [[Int]]]
            let p = places(graph["p"] as! [Int]), q = places(graph["q"] as! [Int])
            let matrices = ["u", "w", "s", "e"].map { matrix(edges[$0]!) }
            let answers: [String: String]
            if graph["next"] as! Bool {
                let model = RandomFairNext(uEdges: matrices[0], wEdges: matrices[1], sEdges: matrices[2], eEdges: matrices[3],
                                           p: p, q: q)
                answers = try check(model, inputs: (0...3).flatMap { [.u(to: $0), .w(to: $0), .s(to: $0), .e(to: $0)] })
            } else {
                let model = RandomFairPlain(uEdges: matrices[0], wEdges: matrices[1], sEdges: matrices[2], eEdges: matrices[3],
                                            p: p, q: q)
                answers = try check(model, inputs: (0...3).flatMap { [.u(to: $0), .w(to: $0), .s(to: $0), .e(to: $0)] })
            }
            for (claim, tlcName) in [("eventually", "Eventually"), ("alwaysEventually", "AlwaysEventually"),
                                     ("eventuallyAlways", "EventuallyAlways"), ("leadsTo", "LeadsTo")] {
                lines.append("g\(index) \(tlcName) \(answers[claim] ?? "missing")")
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: directory + "/swift.txt", atomically: true, encoding: .utf8)
        print("wrote \(lines.count) answers to \(directory)/swift.txt")
    }

    static func check<Model: _LinkedComposable>(_ model: Model, inputs: [Model._Input]) throws -> [String: String] {
        guard let side = CompositionSide(model, inputs: inputs, checkDeadlock: false) else { return [:] }
        let run = try ComposedCheck(side, budget: 1_000)
        var answers: [String: String] = [:]
        for (claim, status) in run.temporal {
            let name = String(claim.split(separator: ".").last!)
            switch status {
            case .satisfied: answers[name] = "held"
            case .violated: answers[name] = "violated"
            default: answers[name] = "undecided"
            }
        }
        return answers
    }
}
