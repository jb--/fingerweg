import CoreGraphics

/// What Vision saw in one camera frame, for everyone in it. All points are
/// normalized (0…1), origin bottom-left, in the unmirrored camera image.
struct Sighting {
    var faces: [CGRect] = []
    var hands: [[CGPoint]] = []
    var bodies: [[Joint: CGPoint]] = []
    var television: TelevisionFrame?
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
    var heads: [CGRect] = []
    var mouths: [CGRect] = []
    var reason: String?
    var hits: [CGPoint] = []

    var touching: Bool { reason != nil }
}

/// Fires when any hand reaches any head in the picture. Hands are not matched
/// to people, so one person touching another's head counts as well.
enum Detector {
    static func analyze(_ sighting: Sighting, settings: DetectorSettings) -> Analysis {
        let scale = settings.zoneScale
        var heads = sighting.faces.map { faceZone($0, scale: scale) }

        // Each body gets the face zone it overlaps, or its own estimate when its
        // face was not found (turned away, covered by a hand).
        var bodyHeads: [(body: [Sighting.Joint: CGPoint], head: CGRect)] = []
        for body in sighting.bodies {
            guard let estimate = bodyZone(body, scale: scale) else { continue }
            if let face = heads.first(where: { $0.intersects(estimate) }) {
                bodyHeads.append((body, face))
            } else {
                heads.append(estimate)
                bodyHeads.append((body, estimate))
            }
        }

        var analysis = Analysis(heads: heads)
        guard !heads.isEmpty else { return analysis }
        let inAnyHead = { (point: CGPoint) in heads.contains { $0.contains(point) } }

        let handHits = sighting.hands.flatMap { $0 }.filter(inAnyHead)
        if !handHits.isEmpty {
            analysis.reason = "Hand am Kopf"
            analysis.hits = handHits
            return analysis
        }

        let wristHits = sighting.bodies.flatMap { [$0[.leftWrist], $0[.rightWrist]] }.compactMap { $0 }.filter(inAnyHead)
        if !wristHits.isEmpty {
            analysis.reason = "Handgelenk am Kopf"
            analysis.hits = wristHits
            return analysis
        }

        if settings.elbowSignal {
            let elbows = bodyHeads.compactMap { raisedElbow($0.body, head: $0.head) }
            if !elbows.isEmpty {
                analysis.reason = "Hand hinterm Kopf"
                analysis.hits = elbows
            }
        }
        return analysis
    }

    /// The face box widened for ears and hair and lowered a little for the chin.
    static func faceZone(_ face: CGRect, scale: Double) -> CGRect {
        let w = face.width, h = face.height
        let side = w * 0.35 * scale
        return CGRect(x: face.minX - side,
                      y: face.minY - h * 0.25 * scale,
                      width: w + 2 * side,
                      height: h * (1 + 0.25 * scale + 0.7 * scale))
    }

    /// A box around a body pose's head joints, sized by its shoulder width.
    static func bodyZone(_ body: [Sighting.Joint: CGPoint], scale: Double) -> CGRect? {
        let joints: [Sighting.Joint] = [.nose, .leftEye, .rightEye, .leftEar, .rightEar]
        let points = joints.compactMap { body[$0] }
        guard points.count >= 2 else { return nil }

        let center = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                             y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        var size: CGFloat = 0.18
        if let l = body[.leftShoulder], let r = body[.rightShoulder] {
            size = max(abs(l.x - r.x) * 0.75, 0.08)
        }
        size *= scale
        return CGRect(x: center.x - size * 0.6, y: center.y - size * 0.6,
                      width: size * 1.2, height: size * 1.5)
    }

    /// An elbow lifted above its shoulder up to about head height, beside the
    /// head. That is the posture of a hand on the back of the head, where the
    /// hand itself is hidden from the camera.
    private static func raisedElbow(_ body: [Sighting.Joint: CGPoint], head: CGRect) -> CGPoint? {
        let sides: [(Sighting.Joint, Sighting.Joint)] = [(.leftElbow, .leftShoulder), (.rightElbow, .rightShoulder)]
        for (elbowJoint, shoulderJoint) in sides {
            guard let elbow = body[elbowJoint], let shoulder = body[shoulderJoint] else { continue }
            let lifted = elbow.y > shoulder.y + head.height * 0.3 && elbow.y > head.minY
            let beside = abs(elbow.x - head.midX) < head.width * 1.6
            if lifted && beside { return elbow }
        }
        return nil
    }
}
