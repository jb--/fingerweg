import CoreGraphics

/// What Vision saw in one camera frame. All points are normalized (0…1),
/// origin bottom-left, in the unmirrored camera image.
struct Sighting {
    var face: CGRect?
    var hands: [[CGPoint]] = []
    var body: [Joint: CGPoint] = [:]
    var image: CGImage?

    enum Joint: CaseIterable {
        case nose, leftEye, rightEye, leftEar, rightEar, neck
        case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    }
}

struct DetectorSettings {
    /// Scales how far the head zone reaches beyond the face (hair, ears, chin).
    var zoneScale: Double = 1
    /// Counts a raised elbow next to the head as a hand behind the head.
    var elbowSignal = true
}

struct Analysis {
    var head: CGRect?
    var reason: String?
    var hits: [CGPoint] = []

    var touching: Bool { reason != nil }
}

enum Detector {
    static func analyze(_ sighting: Sighting, settings: DetectorSettings) -> Analysis {
        guard let head = headZone(sighting, scale: settings.zoneScale) else { return Analysis() }
        var analysis = Analysis(head: head)

        let handHits = sighting.hands.flatMap { $0 }.filter(head.contains)
        if !handHits.isEmpty {
            analysis.reason = "Hand am Kopf"
            analysis.hits = handHits
            return analysis
        }

        let wrists = [sighting.body[.leftWrist], sighting.body[.rightWrist]].compactMap { $0 }
        let wristHits = wrists.filter(head.contains)
        if !wristHits.isEmpty {
            analysis.reason = "Handgelenk am Kopf"
            analysis.hits = wristHits
            return analysis
        }

        if settings.elbowSignal, let elbow = raisedElbow(sighting, head: head) {
            analysis.reason = "Hand hinterm Kopf"
            analysis.hits = [elbow]
        }
        return analysis
    }

    /// The face box widened for ears and hair, or a box around the body
    /// pose's head joints when no face was found (turned away, covered by a hand).
    static func headZone(_ sighting: Sighting, scale: Double) -> CGRect? {
        if let face = sighting.face {
            let w = face.width, h = face.height
            let side = w * 0.35 * scale
            return CGRect(x: face.minX - side,
                          y: face.minY - h * 0.25 * scale,
                          width: w + 2 * side,
                          height: h * (1 + 0.25 * scale + 0.7 * scale))
        }

        let joints: [Sighting.Joint] = [.nose, .leftEye, .rightEye, .leftEar, .rightEar]
        let points = joints.compactMap { sighting.body[$0] }
        guard points.count >= 2 else { return nil }

        let center = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                             y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        var size: CGFloat = 0.18
        if let l = sighting.body[.leftShoulder], let r = sighting.body[.rightShoulder] {
            size = max(abs(l.x - r.x) * 0.75, 0.08)
        }
        size *= scale
        return CGRect(x: center.x - size * 0.6, y: center.y - size * 0.6,
                      width: size * 1.2, height: size * 1.5)
    }

    /// An elbow lifted above its shoulder up to about head height, beside the
    /// head. That is the posture of a hand on the back of the head, where the
    /// hand itself is hidden from the camera.
    private static func raisedElbow(_ sighting: Sighting, head: CGRect) -> CGPoint? {
        let sides: [(Sighting.Joint, Sighting.Joint)] = [(.leftElbow, .leftShoulder), (.rightElbow, .rightShoulder)]
        for (elbowJoint, shoulderJoint) in sides {
            guard let elbow = sighting.body[elbowJoint], let shoulder = sighting.body[shoulderJoint] else { continue }
            let lifted = elbow.y > shoulder.y + head.height * 0.3 && elbow.y > head.minY
            let beside = abs(elbow.x - head.midX) < head.width * 1.6
            if lifted && beside { return elbow }
        }
        return nil
    }
}
