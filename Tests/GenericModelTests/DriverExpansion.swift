@testable import SwiftTLA

/// The runtime design's `Driver<Model>`, written out by hand as the macro would expand it, on the one model protocol:
/// a model, its inbox, and the actor's steps, each the delivery of the inbox's front or one of the model's own turns.
/// The composer checks it as it checks linked holders, so no machine of the model is needed.
struct Driver<Model: _LinkedComposable>: _LinkedComposable {
    enum Input: Sendable {
        case send(Model._Input)
    }

    enum Turn: Equatable, Sendable {
        case deliver
        case model(Model._Turn)
    }

    typealias _Input = Input
    typealias _Turn = Turn
    typealias _Said = Never
    typealias _Action = Input
    typealias _Output = Never

    let capacity: Int
    private(set) var model: Model
    private(set) var inbox: [Model._Input] = []
    var _said: [Never] = []

    init(_ model: Model, capacity: Int) {
        self.model = model
        self.capacity = capacity
    }

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        if !inbox.isEmpty { try visit(.deliver) }
        try model._turns { (turn: Model._Turn) throws(E) in try visit(.model(turn)) }
    }

    static var _strong: Bool { false }
    static func _sends(_: Turn) -> LinkSlots { .none }
    static func _sends(_: Input) -> LinkSlots { .none }
    static func _port(_ said: Never) -> Int {}

    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .deliver:
            // The model's check comes first; the inbox's take, after the model's write, is known to hold.
            guard model._apply(inbox[0]) else { return false }
            inbox.removeFirst()
        case .model(let turn):
            guard model._take(turn) else { return false }
        }
        precondition(model._said.isEmpty, "A driven model that says nothing.")
        return true
    }

    mutating func _apply(_ input: Input) -> Bool {
        switch input {
        case .send(let message):
            guard inbox.count < capacity else { return false }
            inbox.append(message)
            return true
        }
    }

    var _linkedKey: AnyHashable {
        AnyHashable([model._linkedKey, AnyHashable(inbox.map(Model._linkedKey))])
    }

    var _linkedFormal: TLAValue { .string("\(model._linkedFormal) \(inbox.map(Model._linkedFormal))") }
    static func _linkedKey(_ input: Input) -> AnyHashable {
        switch input { case .send(let message): Model._linkedKey(message) }
    }
    static func _linkedFormal(_ input: Input) -> TLAValue {
        switch input { case .send(let message): Model._linkedFormal(message) }
    }
    static func _linkedName(_: Input) -> String { "send" }
    static func _linkedName(_ turn: Turn) -> String {
        switch turn {
        case .deliver: "deliver"
        case .model(let turn): Model._linkedName(turn)
        }
    }
    func _compose(_: inout _LinkWiring<Self>) {}
    static func _linkedInput(_ action: Input) -> Input { action }
    static func _linkedOutput(_: Never) -> Never? {}
    static func _linkedOutputFormal(_ output: Never) -> TLAValue {}
}
