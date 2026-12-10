import Foundation

/// TV mode: remembers how many people are watching and locks when one leaves.
/// The lock ends when everyone is back or the lock time runs out; after a
/// timeout the smaller group becomes the new expected count.
struct Headcount {
    /// Someone must be missing this long before the screen locks.
    static let missingDelay = 1.5
    /// A larger group must be seen this long before it becomes the expected count.
    static let joinDelay = 2.0
    /// Everyone must be back this long before the lock ends.
    static let returnDelay = 0.5

    private(set) var expected = 0
    private(set) var lockedUntil: Date?
    private var lowSince: Date?
    private var highSince: Date?
    private var backSince: Date?

    var isLocked: Bool { lockedUntil != nil }

    /// Feeds the current number of people. Returns true when a new lock starts.
    mutating func update(people: Int, now: Date, lockSeconds: Double) -> Bool {
        if let until = lockedUntil {
            if people >= expected {
                let since = backSince ?? now
                backSince = since
                if now.timeIntervalSince(since) >= Self.returnDelay { unlock() }
            } else {
                backSince = nil
            }
            if isLocked, now >= until {
                expected = people
                unlock()
            }
            return false
        }

        if people > expected {
            let since = highSince ?? now
            highSince = since
            if expected == 0 || now.timeIntervalSince(since) >= Self.joinDelay {
                expected = people
                highSince = nil
            }
        } else {
            highSince = nil
        }

        if people < expected {
            let since = lowSince ?? now
            lowSince = since
            if now.timeIntervalSince(since) >= Self.missingDelay {
                lockedUntil = now.addingTimeInterval(lockSeconds)
                lowSince = nil
                return true
            }
        } else {
            lowSince = nil
        }
        return false
    }

    /// Forgets the expected count; the next sighting sets it again.
    mutating func reset() {
        self = Headcount()
    }

    private mutating func unlock() {
        lockedUntil = nil
        backSince = nil
        lowSince = nil
    }
}
