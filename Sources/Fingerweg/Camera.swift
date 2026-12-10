import AVFoundation
import CoreImage
import Vision

/// Runs the camera and Vision on a background queue and hands each analysed
/// frame to `onSighting` on the main queue, about ten times a second.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onSighting: ((Sighting) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "fingerweg.camera")
    private let ciContext = CIContext()
    private var lastFrame: CFAbsoluteTime = 0
    private var input: AVCaptureDeviceInput?
    // Read on the camera queue, written from main. A stale read costs one frame.
    private var wantsImage = false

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

    var isRunning: Bool { session.isRunning }

    func setWantsImage(_ value: Bool) {
        queue.async { self.wantsImage = value }
    }

    /// Starts the camera with the given device, or the built-in one.
    func start(deviceID: String?) throws {
        let devices = Self.devices
        guard let device = devices.first(where: { $0.uniqueID == deviceID })
            ?? devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
            ?? devices.first
        else { throw CameraError.noCamera }

        if input?.device.uniqueID != device.uniqueID {
            let newInput = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            if let input { session.removeInput(input) }
            if session.canAddInput(newInput) { session.addInput(newInput) }
            if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
            session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .medium
            session.commitConfiguration()
            input = newInput
        }
        if !session.isRunning {
            queue.async { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastFrame >= 0.09, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now

        let faces = VNDetectFaceRectanglesRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 2
        let body = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        try? handler.perform([faces, hands, body])

        var sighting = Sighting()
        sighting.face = faces.results?.max { $0.boundingBox.area < $1.boundingBox.area }?.boundingBox
        sighting.hands = (hands.results ?? []).map { hand in
            ((try? hand.recognizedPoints(.all)) ?? [:]).values
                .filter { $0.confidence > 0.3 }
                .map(\.location)
        }
        if let pose = body.results?.first, let points = try? pose.recognizedPoints(.all) {
            for joint in Sighting.Joint.allCases {
                if let point = points[joint.visionName], point.confidence > 0.3 {
                    sighting.body[joint] = point.location
                }
            }
        }
        if wantsImage {
            let image = CIImage(cvPixelBuffer: pixels)
            sighting.image = ciContext.createCGImage(image, from: image.extent)
        }

        DispatchQueue.main.async { self.onSighting?(sighting) }
    }
}

enum CameraError: LocalizedError {
    case noCamera

    var errorDescription: String? { "Es wurde keine Kamera gefunden." }
}

private extension CGRect {
    var area: CGFloat { width * height }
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
