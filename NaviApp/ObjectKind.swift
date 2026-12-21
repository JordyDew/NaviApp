import Foundation

/// The things NaviApp can look for. Labels are the (lowercased) class names of the
/// Open Images V7 YOLO model that `scripts/export_model.py` exports.
/// To add an object: add a case here and a line in `Intents.swift`.
enum ObjectKind: String, CaseIterable, Identifiable {
    case door
    case seat
    case trashBin
    case stairs
    case escalator
    case crosswalk

    var id: String { rawValue }

    var singular: String {
        switch self {
        case .door: return "deur"
        case .seat: return "zitplaats"
        case .trashBin: return "vuilbak"
        case .stairs: return "trap"
        case .escalator: return "roltrap"
        case .crosswalk: return "zebrapad"
        }
    }

    var plural: String {
        switch self {
        case .door: return "deuren"
        case .seat: return "zitplaatsen"
        case .trashBin: return "vuilbakken"
        case .stairs: return "trappen"
        case .escalator: return "roltrappen"
        case .crosswalk: return "zebrapaden"
        }
    }

    var capitalized: String { singular.prefix(1).uppercased() + singular.dropFirst() }

    /// Model labels. The model has no escalator class: escalators come out as stairs,
    /// and moving steps tell them apart. Crosswalks are found from the stripes on the ground.
    var labels: Set<String> {
        switch self {
        case .door: return ["door"]
        case .seat: return ["chair", "bench", "couch", "stool", "studio couch", "sofa bed"]
        case .trashBin: return ["waste container"]
        case .stairs, .escalator: return ["stairs"]
        case .crosswalk: return []
        }
    }

    var minConfidence: Float {
        switch self {
        case .seat: return 0.40
        default: return 0.35
        }
    }

    /// Two sightings closer than this (horizontally, in metres) are the same object.
    var mergeRadius: Float {
        switch self {
        case .door: return 0.8
        case .seat, .trashBin: return 0.5
        case .stairs, .escalator: return 1.0
        case .crosswalk: return 1.5
        }
    }

    /// Guidance ends this far (horizontally, in metres) from the object.
    var arrivalDistance: Float {
        switch self {
        case .stairs, .escalator: return 1.2
        case .crosswalk: return 1.0
        default: return 0.9
        }
    }

    /// Whether to measure how the object moves in the image (escalator steps).
    var measuresMotion: Bool { self == .stairs || self == .escalator }

    static let personLabels: Set<String> = ["person", "man", "woman", "boy", "girl"]

}
