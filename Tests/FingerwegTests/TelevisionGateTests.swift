import Foundation
import XCTest
@testable import Fingerweg

final class TelevisionGateTests: XCTestCase {
    private let mouths = [
        CGRect(x: 0.2, y: 0.4, width: 0.1, height: 0.05),
        CGRect(x: 0.7, y: 0.4, width: 0.1, height: 0.05),
    ]

    func testUnlocksOnlyAfterExactlyTwoClearFacesAndRelocksForCountChanges() {
        var gate = TelevisionGate(expectedViewers: 2, startedAt: 10)
        XCTAssertEqual(gate.status(at: 10), .waitingForCamera)

        gate.observe(frame(at: 10.1, count: 1), now: 10.1)
        XCTAssertEqual(gate.status(at: 10.1), .wrongFaceCount(1))

        gate.observe(frame(at: 10.2), now: 10.2)
        XCTAssertEqual(gate.status(at: 10.2), .checking)
        gate.observe(frame(at: 10.85), now: 10.85)
        XCTAssertEqual(gate.status(at: 10.85), .unlocked)

        gate.observe(frame(at: 11, count: 3), now: 11)
        XCTAssertEqual(gate.status(at: 11), .wrongFaceCount(3))
        gate.observe(frame(at: 11.1), now: 11.1)
        XCTAssertEqual(gate.status(at: 11.1), .checking)
        gate.observe(frame(at: 11.2, count: 1), now: 11.2)
        XCTAssertEqual(gate.status(at: 11.2), .wrongFaceCount(1))
    }

    func testFingerAtEitherMouthAndMissingLandmarksBlockTheScreen() {
        var gate = TelevisionGate(expectedViewers: 2, startedAt: 10)
        for (index, mouth) in mouths.enumerated() {
            let time = 10.1 + Double(index) * 0.1
            let finger = CGPoint(x: mouth.midX, y: mouth.midY)
            gate.observe(frame(at: time, fingers: [finger]), now: time)
            XCTAssertEqual(gate.status(at: time), .fingerAtMouth)
        }

        gate.observe(TelevisionFrame(capturedAt: 10.3, faceCount: 2, mouths: [mouths[0]], fingers: []), now: 10.3)
        XCTAssertEqual(gate.status(at: 10.3), .mouthNotVisible)

        let fingerAwayFromMouth = CGPoint(x: mouths[1].midX, y: 0.6)
        gate.observe(frame(at: 10.4, fingers: [fingerAwayFromMouth]), now: 10.4)
        gate.observe(frame(at: 11.05, fingers: [fingerAwayFromMouth]), now: 11.05)
        XCTAssertEqual(gate.status(at: 11.05), .unlocked)

        let fingerAtSecondMouth = CGPoint(x: mouths[1].midX, y: mouths[1].midY)
        gate.observe(frame(at: 11.1, fingers: [fingerAtSecondMouth]), now: 11.1)
        XCTAssertEqual(gate.status(at: 11.1), .fingerAtMouth)
    }

    func testIgnoresOldFramesAndRelocksWhenCameraStopsOrFails() {
        var gate = TelevisionGate(expectedViewers: 2, startedAt: 10)
        gate.observe(frame(at: 9.9), now: 10.1)
        XCTAssertEqual(gate.status(at: 10.1), .waitingForCamera)

        gate.observe(frame(at: 10.1), now: 10.1)
        gate.observe(frame(at: 10.75), now: 10.75)
        XCTAssertEqual(gate.status(at: 10.75), .unlocked)
        XCTAssertEqual(gate.status(at: 11.6), .waitingForCamera)

        gate.observe(frame(at: 11.7), now: 11.7)
        XCTAssertEqual(gate.status(at: 11.7), .checking)
        gate.observe(frame(at: 12.35), now: 12.35)
        XCTAssertEqual(gate.status(at: 12.35), .unlocked)
        gate.observe(nil, now: 12.4)
        XCTAssertEqual(gate.status(at: 12.4), .waitingForCamera)
        gate.observe(frame(at: 12.5), now: 12.5)
        XCTAssertEqual(gate.status(at: 12.5), .checking)
    }

    func testMouthZoneUsesImageCoordinates() throws {
        let face = CGRect(x: 0.5, y: 0.2, width: 0.25, height: 0.5)
        let lips = [CGPoint(x: 0.25, y: 0.1), CGPoint(x: 0.75, y: 0.2)]
        let zone = try XCTUnwrap(TelevisionFrame.mouthZone(lips: lips, in: face))
        XCTAssertEqual(zone.midX, 0.625, accuracy: 0.001)
        XCTAssertEqual(zone.midY, 0.275, accuracy: 0.001)
        XCTAssertTrue(zone.contains(CGPoint(x: 0.6, y: 0.26)))
        XCTAssertFalse(zone.contains(CGPoint(x: 0.6, y: 0.45)))
    }

    private func frame(at time: TimeInterval, count: Int = 2, fingers: [CGPoint] = []) -> TelevisionFrame {
        TelevisionFrame(capturedAt: time, faceCount: count, mouths: mouths, fingers: fingers)
    }
}
