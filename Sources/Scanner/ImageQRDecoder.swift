import CoreImage
import Foundation
import Vision

/// Reads a QR code from a still image.
enum ImageQRDecoder {
    static func decode(_ imageData: Data) async throws -> String? {
        do {
            var request = DetectBarcodesRequest()
            request.symbologies = [.qr]
            let observations = try await request.perform(on: imageData)
            if let text = observations.lazy.compactMap(\.payloadString).first { return text }
        } catch {
            // Vision's barcode model can't load on the simulator ("Failed to create
            // barcode detector"); fall through to CoreImage, which runs anywhere.
        }
        return decodeWithCoreImage(imageData)
    }

    static func decodeWithCoreImage(_ imageData: Data) -> String? {
        guard let image = CIImage(data: imageData),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { return nil }
        return detector.features(in: image)
            .compactMap { ($0 as? CIQRCodeFeature)?.messageString }
            .first
    }
}
