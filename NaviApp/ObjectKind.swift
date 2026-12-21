import Foundation

/// The things NaviApp can look for. Labels are the (lowercased) class names of the
/// Open Images V7 YOLO model that `scripts/export_model.py` exports.
enum ObjectKind: String, CaseIterable, Identifiable {
    case door
    case seat
    case trashBin

    var id: String { rawValue }

    var singular: String {
        switch self {
        case .door: return "deur"
        case .seat: return "zitplaats"
        case .trashBin: return "vuilbak"
        }
    }

    var plural: String {
        switch self {
        case .door: return "deuren"
        case .seat: return "zitplaatsen"
        case .trashBin: return "vuilbakken"
        }
    }

    var capitalized: String { singular.prefix(1).uppercased() + singular.dropFirst() }

    var labels: Set<String> {
        switch self {
        case .door: return ["door"]
        case .seat: return ["chair", "bench", "couch", "stool", "studio couch", "sofa bed"]
        case .trashBin: return ["waste container"]
        }
    }

    var minConfidence: Float {
        switch self {
        case .door: return 0.35
        case .seat: return 0.40
        case .trashBin: return 0.35
        }
    }

    /// Two sightings closer than this (horizontally, in metres) are the same object.
    var mergeRadius: Float {
        switch self {
        case .door: return 0.8
        case .seat: return 0.5
        case .trashBin: return 0.5
        }
    }

    static let personLabels: Set<String> = ["person", "man", "woman", "boy", "girl"]
}
