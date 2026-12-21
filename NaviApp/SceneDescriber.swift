import CoreImage
import CoreVideo
import Foundation
import UIKit

/// "Navi, beschrijf": sends one camera picture to Claude and returns a short Dutch
/// description. Only on request, and only with the setting on and an API key entered.
enum SceneDescriber {
    enum Failure: Error {
        case noKey
        case network
        case refused
        case bad(String)
    }

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let model = "claude-opus-5-5"

    private static let prompt = """
    Je beschrijft een foto voor een blinde persoon die met een witte stok loopt. \
    De foto komt van een telefoon op de borst; links en rechts zijn die van de persoon. \
    Beschrijf in het Nederlands, in hoogstens vier korte zinnen: waar de persoon is, \
    wat er recht voor de persoon is, en wat belangrijk is om te weten (deuren, trappen, \
    obstakels, bordjes met hun tekst). Zeg nooit dat iets veilig is. \
    Geen opsommingstekens, geen inleiding.
    """

    /// JPEG of a camera frame, upright and scaled down, for sending.
    static func jpeg(from pixels: CVPixelBuffer, maxSide: CGFloat = 1280) -> Data? {
        let image = CIImage(cvPixelBuffer: pixels).oriented(.right)
        let scale = min(1, maxSide / max(image.extent.width, image.extent.height))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.7)
    }

    static func describe(jpeg: Data, completion: @escaping (Result<String, Failure>) -> Void) {
        guard let key = APIKeyStore.key else {
            completion(.failure(.noKey))
            return
        }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "output_config": ["effort": "low"],
            // On a policy decline, the API retries on a fallback model in the same call.
            "fallbacks": "default",
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
                    ["type": "text", "text": prompt],
                ],
            ]],
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: Result<String, Failure>
            if error != nil || data == nil {
                result = .failure(.network)
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                let message = (try? JSONSerialization.jsonObject(with: data!) as? [String: Any])
                    .flatMap { $0["error"] as? [String: Any] }
                    .flatMap { $0["message"] as? String } ?? "fout \(http.statusCode)"
                result = .failure(.bad(message))
            } else if let json = try? JSONSerialization.jsonObject(with: data!) as? [String: Any] {
                if json["stop_reason"] as? String == "refusal" {
                    result = .failure(.refused)
                } else {
                    let blocks = json["content"] as? [[String: Any]] ?? []
                    let text = blocks
                        .filter { $0["type"] as? String == "text" }
                        .compactMap { $0["text"] as? String }
                        .joined(separator: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    result = text.isEmpty ? .failure(.bad("leeg antwoord")) : .success(text)
                }
            } else {
                result = .failure(.bad("onleesbaar antwoord"))
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}
