import Foundation

struct TelevisionFrame {
    let capturedAt: TimeInterval
    let faceCount: Int
    let mouths: [CGRect]
    let fingers: [CGPoint]

    var mouthHits: [CGPoint] {
        fingers.filter { finger in mouths.contains { $0.contains(finger) } }
    }

    /// Converts face-relative lip landmarks to the same image coordinates as the hands.
    static func mouthZone(lips: [CGPoint], in face: CGRect) -> CGRect? {
        guard let minX = lips.map(\.x).min(), let maxX = lips.map(\.x).max(),
              let minY = lips.map(\.y).min(), let maxY = lips.map(\.y).max(),
              maxX > minX, maxY > minY else { return nil }
        let lipsBox = CGRect(x: face.minX + minX * face.width,
                             y: face.minY + minY * face.height,
                             width: (maxX - minX) * face.width,
                             height: (maxY - minY) * face.height)
        // Allow for small landmark errors, even when the lips are closed.
        return lipsBox.insetBy(dx: -lipsBox.width * 0.12, dy: -face.height * 0.035)
    }
}

struct TelevisionGate {
    enum Status: Equatable {
        case waitingForCamera
        case wrongFaceCount(Int)
        case mouthNotVisible
        case fingerAtMouth
        case checking
        case unlocked
    }

    static let viewerRange = 1...4
    private static let cameraTimeout: TimeInterval = 0.8
    private static let clearDelay: TimeInterval = 0.6

    let expectedViewers: Int
    private let startedAt: TimeInterval
    private var lastFrameAt: TimeInterval?
    private var clearSince: TimeInterval?
    private var lastStatus: Status = .waitingForCamera

    init(expectedViewers: Int, startedAt: TimeInterval) {
        self.expectedViewers = expectedViewers
        self.startedAt = startedAt
    }

    mutating func observe(_ frame: TelevisionFrame?, now: TimeInterval) {
        guard let frame else {
            clearSince = nil
            lastStatus = .waitingForCamera
            return
        }
        guard frame.capturedAt >= startedAt,
              lastFrameAt.map({ frame.capturedAt > $0 }) ?? true else { return }
        if lastFrameAt.map({ frame.capturedAt - $0 >= Self.cameraTimeout }) ?? false {
            clearSince = nil
        }
        lastFrameAt = frame.capturedAt

        if now - frame.capturedAt >= Self.cameraTimeout {
            lastStatus = .waitingForCamera
        } else if frame.faceCount != expectedViewers {
            lastStatus = .wrongFaceCount(frame.faceCount)
        } else if !frame.mouthHits.isEmpty {
            lastStatus = .fingerAtMouth
        } else if frame.mouths.count != expectedViewers {
            lastStatus = .mouthNotVisible
        } else {
            let firstClearFrame = clearSince ?? frame.capturedAt
            clearSince = firstClearFrame
            lastStatus = frame.capturedAt - firstClearFrame >= Self.clearDelay ? .unlocked : .checking
            return
        }
        clearSince = nil
    }

    func status(at now: TimeInterval) -> Status {
        guard let lastFrameAt, now - lastFrameAt < Self.cameraTimeout else { return .waitingForCamera }
        return lastStatus
    }
}
