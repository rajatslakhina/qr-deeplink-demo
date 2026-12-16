import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Testing
import UIKit
@testable import QRDeepLinkDemo

struct ImageQRDecoderTests {
    @Test func decodesGeneratedQRImage() async throws {
        let text = "http://localhost:8000/?src=poster&cmp=x"
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        let code = try #require(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let canvas = code.extent.insetBy(dx: -40, dy: -40)
        let cg = try #require(CIContext().createCGImage(code.composited(over: CIImage(color: .white).cropped(to: canvas)), from: canvas))
        let png = try #require(UIImage(cgImage: cg).pngData())
        #expect(try await ImageQRDecoder.decode(png) == text)
    }

    @Test func returnsNilForImageWithoutCode() async throws {
        let cg = try #require(CIContext().createCGImage(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200)), from: CGRect(x: 0, y: 0, width: 200, height: 200)))
        let png = try #require(UIImage(cgImage: cg).pngData())
        #expect(try await ImageQRDecoder.decode(png) == nil)
    }
}
