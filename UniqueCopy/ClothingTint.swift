import Foundation
import CoreImage
import CoreVideo
import CoreGraphics
import Vision

/// Subtle hue/saturation change applied only to a person's clothes.
/// Person segmentation (Vision, .balanced) runs every Nth frame and the mask is reused in between.
/// Skin (YCbCr range) and an expanded, feathered face/hair region are excluded.
final class ClothingTinter {
    private let hue: CGFloat
    private let sat: CGFloat
    private let every: Int
    private let ctx: CIContext
    private var mask: CIImage?
    /// Test hook: when set, this mask is used instead of running Vision.
    var forcedMask: CIImage?
    private var lastRefresh = -1_000_000
    private(set) var refreshes = 0
    private(set) var framesWithMask = 0
    private(set) var frames = 0
    private(set) var visionSeconds = 0.0

    init(hueRadians: CGFloat, saturation: CGFloat, every: Int, context: CIContext) {
        self.hue = hueRadians
        self.sat = saturation
        self.every = max(1, every)
        self.ctx = context
    }

    func tint(_ img: CIImage, buffer: CVPixelBuffer, index: Int, orientation: Int32 = 1) -> CIImage {
        frames += 1
        if let f = forcedMask { mask = f }
        else if index - lastRefresh >= every {
            refresh(buffer, orientation: orientation)
            lastRefresh = index
        }
        guard let mask = mask,
              let h = CIFilter(name: "CIHueAdjust"),
              let c = CIFilter(name: "CIColorControls"),
              let b = CIFilter(name: "CIBlendWithMask") else { return img }
        framesWithMask += 1
        h.setValue(img, forKey: kCIInputImageKey)
        h.setValue(hue, forKey: kCIInputAngleKey)
        c.setValue(h.outputImage, forKey: kCIInputImageKey)
        c.setValue(sat, forKey: kCIInputSaturationKey)
        b.setValue(c.outputImage, forKey: kCIInputImageKey)
        b.setValue(img, forKey: kCIInputBackgroundImageKey)
        b.setValue(mask, forKey: kCIInputMaskImageKey)
        return b.outputImage?.cropped(to: img.extent) ?? img
    }

    private func refresh(_ buffer: CVPixelBuffer, orientation: Int32) {
        let t0 = Date()
        defer { visionSeconds += Date().timeIntervalSince(t0); refreshes += 1 }
        let swap = orientation >= 5 && orientation <= 8
        let W = swap ? CVPixelBufferGetHeight(buffer) : CVPixelBufferGetWidth(buffer)
        let H = swap ? CVPixelBufferGetWidth(buffer) : CVPixelBufferGetHeight(buffer)
        guard W > 16, H > 16 else { mask = nil; return }

        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: CGImagePropertyOrientation(rawValue: UInt32(orientation)) ?? .up, options: [:])
        let seg = VNGeneratePersonSegmentationRequest()
        seg.qualityLevel = .balanced
        seg.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let faces = VNDetectFaceRectanglesRequest()
        do { try handler.perform([seg, faces]) } catch { mask = nil; return }
        guard let pm = seg.results?.first?.pixelBuffer else { mask = nil; return }

        // small BGRA copy of the frame
        let mw = 160
        let mh = max(8, Int((Double(mw) * Double(H) / Double(W)).rounded()))
        var smallPB: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        guard CVPixelBufferCreate(nil, mw, mh, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &smallPB) == kCVReturnSuccess,
              let small = smallPB else { mask = nil; return }
        let upright = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]).oriented(forExifOrientation: orientation)
        let frameImg = upright
            .transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(mw) / CGFloat(W), y: CGFloat(mh) / CGFloat(H)))
        ctx.render(frameImg, to: small)

        var bgra = [UInt8](repeating: 0, count: mw * mh * 4)
        CVPixelBufferLockBaseAddress(small, .readOnly)
        if let base = CVPixelBufferGetBaseAddress(small) {
            let bpr = CVPixelBufferGetBytesPerRow(small)
            for y in 0..<mh {
                memcpy(&bgra[y * mw * 4], base + y * bpr, mw * 4)
            }
        }
        CVPixelBufferUnlockBaseAddress(small, .readOnly)

        // person mask resampled to the small grid
        var person = [UInt8](repeating: 0, count: mw * mh)
        CVPixelBufferLockBaseAddress(pm, .readOnly)
        if let pbase = CVPixelBufferGetBaseAddress(pm) {
            let pw = CVPixelBufferGetWidth(pm), ph = CVPixelBufferGetHeight(pm)
            let pbpr = CVPixelBufferGetBytesPerRow(pm)
            for y in 0..<mh {
                let py = min(ph - 1, y * ph / mh)
                let row = pbase.advanced(by: py * pbpr).assumingMemoryBound(to: UInt8.self)
                for x in 0..<mw { person[y * mw + x] = row[min(pw - 1, x * pw / mw)] }
            }
        }
        CVPixelBufferUnlockBaseAddress(pm, .readOnly)

        let rects = (faces.results ?? []).map { $0.boundingBox }
        let clothes = Self.clothesMask(bgra: bgra, w: mw, h: mh, person: person, faces: rects)
        var sum = 0
        for v in clothes { sum += Int(v) }
        if Double(sum) / Double(mw * mh * 255) < 0.005 { mask = nil; return }   // no person / no clothes

        // grey mask -> CGImage (R=G=B=A=m, premultiplied) -> CIImage -> upscale + feather
        var rgba = [UInt8](repeating: 0, count: mw * mh * 4)
        for i in 0..<(mw * mh) {
            let m = clothes[i]
            rgba[i * 4] = m; rgba[i * 4 + 1] = m; rgba[i * 4 + 2] = m; rgba[i * 4 + 3] = m
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: mw * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                        | CGBitmapInfo.byteOrder32Little.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { mask = nil; return }
        let rect = CGRect(x: 0, y: 0, width: W, height: H)
        let up = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(scaleX: CGFloat(W) / CGFloat(mw), y: CGFloat(H) / CGFloat(mh)))
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(2.0, Double(W) * 0.004)])
            .cropped(to: rect)
        mask = up
    }

    /// Pure function (unit-tested): 0...255 clothes mask on a small grid.
    /// faces are Vision rects (normalized, origin bottom-left).
    static func clothesMask(bgra: [UInt8], w: Int, h: Int, person: [UInt8], faces: [CGRect]) -> [UInt8] {
        struct E { var cx: Double; var cy: Double; var rx: Double; var ry: Double }
        let ells: [E] = faces.map { f in
            let minX = Double(f.minX - 0.25 * f.width), maxX = Double(f.maxX + 0.25 * f.width)
            let minYb = Double(f.minY - 0.20 * f.height), maxYb = Double(f.maxY + 0.45 * f.height)   // chin..hair
            return E(cx: (minX + maxX) / 2, cy: 1 - (minYb + maxYb) / 2,
                     rx: max(0.001, (maxX - minX) / 2), ry: max(0.001, (maxYb - minYb) / 2))
        }
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let p = Int(person[i])
                if p < 8 { continue }
                let b = Double(bgra[i * 4]), g = Double(bgra[i * 4 + 1]), r = Double(bgra[i * 4 + 2])
                let cb = 128 - 0.168736 * r - 0.331264 * g + 0.5 * b
                let cr = 128 + 0.5 * r - 0.418688 * g - 0.081312 * b
                if cb >= 77 && cb <= 127 && cr >= 133 && cr <= 173 { continue }   // skin
                var keep = Double(p) / 255
                let nx = (Double(x) + 0.5) / Double(w), ny = (Double(y) + 0.5) / Double(h)
                for e in ells {
                    let dx = (nx - e.cx) / e.rx, dy = (ny - e.cy) / e.ry
                    let d = dx * dx + dy * dy
                    if d < 1 { keep *= 1 - (d < 0.55 ? 1 : (1 - d) / 0.45) }
                }
                out[i] = UInt8(max(0, min(255, keep * 255)))
            }
        }
        // 3x3 box blur so the edge is soft
        var blurred = out
        if w > 2 && h > 2 {
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    var s = 0
                    for dy in -1...1 { for dx in -1...1 { s += Int(out[(y + dy) * w + x + dx]) } }
                    blurred[y * w + x] = UInt8(s / 9)
                }
            }
        }
        return blurred
    }
}
