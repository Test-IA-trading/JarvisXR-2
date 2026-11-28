import Foundation

/// One foreground question, from the first lookup to its last side effect.
/// The main thread delivers answers. The inference queue also reads isActive.
final class JarvisReasoningTurn {
    private enum State { case running, finished, cancelled }
    private let lock = NSLock()
    private var state: State = .running
    private var cancellations: [() -> Void] = []

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state == .running
    }

    func onCancel(_ action: @escaping () -> Void) {
        lock.lock()
        if state == .running { cancellations.append(action) }
        let alreadyCancelled = state == .cancelled
        lock.unlock()
        if alreadyCancelled { action() }
    }

    func cancel() {
        lock.lock()
        guard state == .running else { lock.unlock(); return }
        state = .cancelled
        let actions = cancellations
        cancellations.removeAll()
        lock.unlock()
        for action in actions { action() }
    }

    func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state == .running else { return false }
        state = .finished
        cancellations.removeAll()
        return true
    }
}

/// A health probe contains no question. It can run alongside the optional document
/// lookup. Both callbacks run on main and may return immediately for a cache hit.
enum JarvisAnswerPreparation {
    typealias Article = (title: String, extract: String)

    static func run(
        turn: JarvisReasoningTurn,
        checkPC: (@escaping (Bool) -> Void) -> Void,
        lookup: (@escaping (Article?) -> Void) -> Void,
        ready: @escaping (Bool, Article?) -> Void
    ) {
        var reachable: Bool?
        var article: Article?
        var lookupFinished = false
        var delivered = false
        func deliverIfReady() {
            guard turn.isActive, !delivered, lookupFinished, let reachable else { return }
            delivered = true
            ready(reachable, article)
        }
        guard turn.isActive else { return }
        checkPC { value in
            reachable = value
            deliverIfReady()
        }
        guard turn.isActive else { return }
        lookup { value in
            article = value
            lookupFinished = true
            deliverIfReady()
        }
    }
}
