import Foundation

final class Timer1 {
    var cancelled = false
    func cancel() { cancelled = true }
}

protocol Clock: AnyObject {
    func after(_ seconds: Double, _ f: @escaping () -> Void) -> Timer1
}

final class RealClock: Clock {
    func after(_ seconds: Double, _ f: @escaping () -> Void) -> Timer1 {
        let t = Timer1()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { if !t.cancelled { f() } }
        return t
    }
}

final class ManualClock: Clock {
    private var now = 0
    private var pending: [(Int, Timer1, () -> Void)] = []

    func after(_ seconds: Double, _ f: @escaping () -> Void) -> Timer1 {
        let t = Timer1()
        pending.append((now + Int((seconds * 1000).rounded()), t, f))
        return t
    }

    func advance(_ ms: Int) {
        let target = now + ms
        while true {
            pending.removeAll { $0.1.cancelled }
            guard let i = pending.indices.filter({ pending[$0].0 <= target }).min(by: { pending[$0].0 < pending[$1].0 }) else { break }
            let (at, _, f) = pending.remove(at: i)
            now = at
            f()
        }
        now = target
    }

    func settle() {
        var guardCount = 0
        while guardCount < 1000 {
            pending.removeAll { $0.1.cancelled }
            guard let last = pending.map({ $0.0 }).max() else { break }
            advance(last - now)
            guardCount += 1
        }
    }

    var pendingCount: Int { pending.filter { !$0.1.cancelled }.count }
}
