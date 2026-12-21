import XCTest
import simd
@testable import NaviApp

/// Checks the logic that decides what Navi says, so later changes cannot silently
/// swap left and right or misread a spoken command.
final class PhrasesTests: XCTestCase {
    func testDistance() {
        XCTAssertEqual(Phrases.distance(0.5), "minder dan 1 meter")
        XCTAssertEqual(Phrases.distance(1.5), "1,5 meter")
        XCTAssertEqual(Phrases.distance(2.2), "2 meter")
        XCTAssertEqual(Phrases.distance(4.6), "5 meter")
    }

    func testDirection() {
        XCTAssertEqual(Phrases.direction(0), "recht voor je")
        XCTAssertEqual(Phrases.direction(20), "iets naar rechts")
        XCTAssertEqual(Phrases.direction(-20), "iets naar links")
        XCTAssertEqual(Phrases.direction(-50), "links")
        XCTAssertEqual(Phrases.direction(100), "scherp rechts")
        XCTAssertEqual(Phrases.direction(170), "achter je, draai naar rechts")
    }
}

final class GeometryTests: XCTestCase {
    /// A camera at the origin looking along -z, as ARKit sets it up.
    private let camera = matrix_identity_float4x4

    func testObjectAheadRightIsPositiveAngle() {
        let r = Geometry.relative(simd_float3(1, 0, -1), from: camera)
        XCTAssertEqual(r.angle, 45, accuracy: 0.01)
        XCTAssertEqual(r.distance, sqrt(2), accuracy: 0.001)
    }

    func testObjectToTheLeft() {
        let r = Geometry.relative(simd_float3(-2, 0, 0), from: camera)
        XCTAssertEqual(r.angle, -90, accuracy: 0.01)
        XCTAssertEqual(r.distance, 2, accuracy: 0.001)
    }

    func testHeightDoesNotChangeHorizontalDistance() {
        let r = Geometry.relative(simd_float3(0, 1.5, -3), from: camera)
        XCTAssertEqual(r.distance, 3, accuracy: 0.001)
        XCTAssertEqual(r.angle, 0, accuracy: 0.01)
    }

    func testUprightToNativeRect() {
        // The top-left corner of the upright image is the bottom-left of the native one.
        let native = Geometry.nativeRect(fromUpright: CGRect(x: 0, y: 0, width: 0.2, height: 0.1))
        XCTAssertEqual(native.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(native.maxY, 1, accuracy: 0.0001)
        XCTAssertEqual(native.width, 0.1, accuracy: 0.0001)
        XCTAssertEqual(native.height, 0.2, accuracy: 0.0001)
    }

    func testCameraPosition() {
        var t = matrix_identity_float4x4
        t.columns.3 = simd_float4(1, 2, 3, 1)
        XCTAssertEqual(t.position, simd_float3(1, 2, 3))
    }
}

final class FloorTests: XCTestCase {
    /// A few points down a stairwell must not pull the floor down with them.
    func testFloorIsTheDensestBandNotTheLowest() {
        let floor = (0..<40).map { i in simd_float3(Float(i) * 0.05, -1.3, -1) }
        let stairwell = (0..<10).map { i in simd_float3(Float(i) * 0.05, -1.8, -2) }
        let estimate = SpaceMap.estimateFloor(floor + stairwell, cameraY: 0)
        XCTAssertNotNil(estimate)
        XCTAssertEqual(estimate ?? 0, -1.3, accuracy: 0.03)
    }

    func testNoFloorWithTooFewPoints() {
        let points = (0..<10).map { i in simd_float3(Float(i), -1.3, 0) }
        XCTAssertNil(SpaceMap.estimateFloor(points, cameraY: 0))
    }
}

final class VoiceCommandTests: XCTestCase {
    func testFindObjects() {
        XCTAssertEqual(VoiceCommand.parse("zoek een deur"), .find(.door))
        XCTAssertEqual(VoiceCommand.parse("breng me naar de roltrap"), .find(.escalator))
        XCTAssertEqual(VoiceCommand.parse("breng me naar de lift"), .find(.elevator))
        XCTAssertEqual(VoiceCommand.parse("zoek een trap"), .find(.stairs))
        XCTAssertEqual(VoiceCommand.parse("zoek een stoel"), .find(.seat))
    }

    func testLiftButtons() {
        XCTAssertEqual(VoiceCommand.parse("knoppen"), .liftButtons)
        XCTAssertEqual(VoiceCommand.parse("knop 3"), .liftButton(3))
        XCTAssertEqual(VoiceCommand.parse("knop drie"), .liftButton(3))
        XCTAssertEqual(VoiceCommand.parse("knop min 1"), .liftButton(-1))
        XCTAssertEqual(VoiceCommand.parse("knop gelijkvloers"), .liftButton(0))
    }

    func testOtherCommands() {
        XCTAssertEqual(VoiceCommand.parse("omweg"), .detour)
        XCTAssertEqual(VoiceCommand.parse("lees het bordje"), .readSign)
        XCTAssertEqual(VoiceCommand.parse("beschrijf"), .describe)
        XCTAssertEqual(VoiceCommand.parse("foute melding"), .incident)
        XCTAssertEqual(VoiceCommand.parse("volgende"), .next)
        XCTAssertEqual(VoiceCommand.parse("stop"), .stop)
        XCTAssertEqual(VoiceCommand.parse("uit"), .naviOff)
        XCTAssertNil(VoiceCommand.parse("   "))
    }
}

final class LiftPanelTests: XCTestCase {
    func testFloorLabels() {
        XCTAssertEqual(LiftPanel.floor(from: "3"), 3)
        XCTAssertEqual(LiftPanel.floor(from: "-1"), -1)
        XCTAssertEqual(LiftPanel.floor(from: "−2"), -2)
        XCTAssertEqual(LiftPanel.floor(from: "E"), 0)
        XCTAssertNil(LiftPanel.floor(from: "Lift"))
        XCTAssertNil(LiftPanel.floor(from: "1234"))
    }

    func testSpokenFloor() {
        XCTAssertEqual(LiftPanel.spoken(-1), "min 1")
        XCTAssertEqual(LiftPanel.spoken(4), "4")
    }

    func testFingerInstruction() {
        let button = CGRect(x: 0.5, y: 0.45, width: 0.05, height: 0.05)
        XCTAssertEqual(LiftPanel.instruction(finger: CGPoint(x: 0.2, y: 0.475), button: button), "naar rechts")
        XCTAssertEqual(LiftPanel.instruction(finger: CGPoint(x: 0.525, y: 0.3), button: button), "lager")
        XCTAssertNil(LiftPanel.instruction(finger: CGPoint(x: 0.525, y: 0.475), button: button))
    }

    func testDescribeRows() {
        let size = CGSize(width: 0.05, height: 0.05)
        let buttons = [
            LiftButton(floor: 2, box: CGRect(origin: CGPoint(x: 0.6, y: 0.5), size: size)),
            LiftButton(floor: 3, box: CGRect(origin: CGPoint(x: 0.4, y: 0.3), size: size)),
            LiftButton(floor: 1, box: CGRect(origin: CGPoint(x: 0.4, y: 0.5), size: size)),
            LiftButton(floor: 4, box: CGRect(origin: CGPoint(x: 0.6, y: 0.3), size: size)),
        ]
        XCTAssertEqual(LiftPanel.describe(buttons), "Liftknoppen van boven naar onder: 3 en 4, 1 en 2.")
    }

    func testLiftDoor() {
        let door = CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.6)
        let numberBeside = CGRect(x: 0.65, y: 0.5, width: 0.02, height: 0.02)
        let handle = CGRect(x: 0.5, y: 0.5, width: 0.02, height: 0.02)
        XCTAssertTrue(LiftPanel.isLiftDoor(door, handles: [], hints: [numberBeside]))
        XCTAssertFalse(LiftPanel.isLiftDoor(door, handles: [handle], hints: [numberBeside]))
        XCTAssertFalse(LiftPanel.isLiftDoor(door, handles: [], hints: []))
    }
}

final class ObjectKindTests: XCTestCase {
    /// Every object must be known to Siri, or "zoek een ..." cannot reach it.
    func testEveryKindHasASiriName() {
        XCTAssertEqual(ObjectKind.caseDisplayRepresentations.count, ObjectKind.allCases.count)
    }

    func testEveryKindCanBeFound() {
        for kind in ObjectKind.allCases {
            XCTAssertTrue(!kind.labels.isEmpty || kind == .crosswalk, "\(kind) heeft geen labels")
            XCTAssertFalse(kind.singular.isEmpty)
            XCTAssertFalse(kind.plural.isEmpty)
        }
    }
}
