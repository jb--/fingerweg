import AVFoundation
import CoreImage
import Vision

/// Runs the camera and Vision on a background queue and hands each analysed
/// frame to `onSighting` on the main queue, about ten times a second.
/// Collects faces and hands, together with body poses or lip landmarks for the active mode.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private static let fingerJoints: [VNHumanHandPoseObservation.JointName] = [
        .thumbTip, .thumbIP, .indexTip, .indexDIP, .middleTip, .middleDIP,
        .ringTip, .ringDIP, .littleTip, .littleDIP,
    ]

    var onSighting: ((Sighting) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "fingerweg.camera")
    private let ciContext = CIContext()
    private var lastFrame: TimeInterval = 0
    private var input: AVCaptureDeviceInput?
    private var wantsImage = false
    private var televisionMode = false

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices
    }

    override init() {
        super.init()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
    }

    func setWantsImage(_ value: Bool) {
        queue.async { self.wantsImage = value }
    }

    /// Starts the selected camera and reports whether the input or analysis mode changed.
    func start(deviceID: String?, televisionMode: Bool) throws -> Bool {
        let devices = Self.devices
        guard let device = devices.first(where: { $0.uniqueID == deviceID })
            ?? devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
            ?? devices.first
        else { throw CameraError.noCamera }

        let changed = try queue.sync {
            let inputChanged = input?.device.uniqueID != device.uniqueID
            let modeChanged = self.televisionMode != televisionMode
            if inputChanged {
                let newInput = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                defer { session.commitConfiguration() }
                if let input { session.removeInput(input) }
                guard session.canAddInput(newInput) else {
                    if let input, session.canAddInput(input) { session.addInput(input) }
                    throw CameraError.configurationFailed
                }
                session.addInput(newInput)
                if session.outputs.isEmpty {
                    guard session.canAddOutput(output) else {
                        session.removeInput(newInput)
                        if let input, session.canAddInput(input) { session.addInput(input) }
                        throw CameraError.configurationFailed
                    }
                    session.addOutput(output)
                }
                session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .medium
                input = newInput
            }
            self.televisionMode = televisionMode
            return inputChanged || modeChanged
        }
        queue.async {
            if !self.session.isRunning { self.session.startRunning() }
        }
        return changed
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFrame >= 0.09, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now

        let faces = VNDetectFaceRectanglesRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 8
        let body = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        var sighting = Sighting()
        if televisionMode {
            sighting.television = try? televisionFrame(capturedAt: now, faces: faces, hands: hands, handler: handler)
        } else {
            try? handler.perform([faces, hands, body])
        }

        sighting.faces = (faces.results ?? []).map(\.boundingBox)
        sighting.hands = (hands.results ?? []).map { hand in
            ((try? hand.recognizedPoints(.all)) ?? [:]).values
                .filter { $0.confidence > 0.3 }
                .map(\.location)
        }
        sighting.bodies = (body.results ?? []).compactMap { pose in
            guard let points = try? pose.recognizedPoints(.all) else { return nil }
            var joints: [Sighting.Joint: CGPoint] = [:]
            for joint in Sighting.Joint.allCases {
                if let point = points[joint.visionName], point.confidence > 0.3 {
                    joints[joint] = point.location
                }
            }
            return joints.isEmpty ? nil : joints
        }
        if wantsImage {
            let image = CIImage(cvPixelBuffer: pixels)
            sighting.image = ciContext.createCGImage(image, from: image.extent)
        }

        DispatchQueue.main.async { self.onSighting?(sighting) }
    }

    private func televisionFrame(capturedAt: TimeInterval, faces: VNDetectFaceRectanglesRequest,
                                 hands: VNDetectHumanHandPoseRequest, handler: VNImageRequestHandler) throws -> TelevisionFrame {
        try handler.perform([faces, hands])
        let visibleFaces = faces.results ?? []
        var mouths: [CGRect] = []
        if !visibleFaces.isEmpty {
            let landmarks = VNDetectFaceLandmarksRequest()
            landmarks.inputFaceObservations = visibleFaces
            try handler.perform([landmarks])
            mouths = (landmarks.results ?? []).compactMap { face in
                guard let lips = face.landmarks?.outerLips else { return nil }
                return TelevisionFrame.mouthZone(lips: lips.normalizedPoints, in: face.boundingBox)
            }
        }
        let fingers = try (hands.results ?? []).flatMap { hand in
            let points = try hand.recognizedPoints(.all)
            return Self.fingerJoints.compactMap { joint -> CGPoint? in
                guard let point = points[joint], point.confidence > 0.3 else { return nil }
                return point.location
            }
        }
        return TelevisionFrame(capturedAt: capturedAt, faceCount: visibleFaces.count,
                               mouths: mouths, fingers: fingers)
    }
}

enum CameraError: LocalizedError {
    case noCamera, configurationFailed

    var errorDescription: String? {
        switch self {
        case .noCamera: "Es wurde keine Kamera gefunden."
        case .configurationFailed: "Die Kamera konnte nicht eingerichtet werden."
        }
    }
}

private extension Sighting.Joint {
    var visionName: VNHumanBodyPoseObservation.JointName {
        switch self {
        case .nose: .nose
        case .leftEye: .leftEye
        case .rightEye: .rightEye
        case .leftEar: .leftEar
        case .rightEar: .rightEar
        case .neck: .neck
        case .leftShoulder: .leftShoulder
        case .rightShoulder: .rightShoulder
        case .leftElbow: .leftElbow
        case .rightElbow: .rightElbow
        case .leftWrist: .leftWrist
        case .rightWrist: .rightWrist
        }
    }
}
