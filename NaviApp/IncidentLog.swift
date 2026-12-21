import Foundation

/// Keeps the last minute of what Navi said and played in memory only. Nothing is written
/// to disk unless the wearer says "Navi, foute melding": then that moment is saved
/// (the recent events and one camera picture) in the app's Documents folder, visible
/// in the Files app under NaviApp, to improve the app later.
final class IncidentLog {
    private var events: [(Date, String)] = []

    func record(_ text: String) {
        let now = Date()
        events.append((now, text))
        events.removeAll { now.timeIntervalSince($0.0) > 60 }
    }

    /// Saves the moment; returns the folder, or nil on failure.
    func save(picture: Data?, extra: String) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: Date())
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let folder = documents.appendingPathComponent("Foute meldingen").appendingPathComponent(stamp)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let lineFormatter = DateFormatter()
            lineFormatter.dateFormat = "HH:mm:ss"
            var text = "Foute melding \(stamp)\n\n\(extra)\n\nLaatste minuut:\n"
            for (date, line) in events {
                text += "\(lineFormatter.string(from: date))  \(line)\n"
            }
            try text.write(to: folder.appendingPathComponent("meldingen.txt"), atomically: true, encoding: .utf8)
            if let picture {
                try picture.write(to: folder.appendingPathComponent("beeld.jpg"))
            }
            return folder
        } catch {
            return nil
        }
    }

    static func deleteAll() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: documents.appendingPathComponent("Foute meldingen"))
    }

    static var savedCount: Int {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let items = try? FileManager.default.contentsOfDirectory(atPath: documents.appendingPathComponent("Foute meldingen").path)
        else { return 0 }
        return items.count
    }
}
