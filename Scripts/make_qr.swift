#!/usr/bin/env swift
// Usage: swift Scripts/make_qr.swift "<text>" out.png
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: make_qr.swift <text> <out.png>\n".utf8)); exit(2)
}
let filter = CIFilter.qrCodeGenerator()
filter.message = Data(args[1].utf8)
filter.correctionLevel = "M"
// White quiet zone around the code so camera scanners lock on.
guard let code = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
      case let canvas = code.extent.insetBy(dx: -48, dy: -48),
      let cg = CIContext().createCGImage(code.composited(over: CIImage(color: .white).cropped(to: canvas)), from: canvas),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { FileHandle.standardError.write(Data("failed to render QR\n".utf8)); exit(1) }
CGImageDestinationAddImage(dest, cg, nil)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
