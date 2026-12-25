/// Picks which of a driver's ready turns runs next: the runtime's own service, which a model names without declaring
/// it (`@Service var scheduler: any TurnOrder`). A check tries every turn in `ready`; an app's answer that is not one
/// of them stops the app. The `Scheduler` engine model checks the app's rule alone.
///
/// The gate and the macro read this requirement from `Gate.libraryServices`, which holds the same text.
public protocol TurnOrder: Sendable {
    func next(of ready: [Int]) -> Int
}
