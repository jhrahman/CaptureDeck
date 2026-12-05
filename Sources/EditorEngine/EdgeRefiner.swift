import Accelerate
import CoreGraphics
import Foundation

/// Sharpens the edge of a cut-out mask so it follows the real edge in the photo.
///
/// Vision's subject mask is accurate in shape but soft at the border (it is computed on a small picture and scaled up). This uses a
/// guided filter (He, Sun & Tang): the mask is re-fitted, locally, as a straight-line function of the photo's brightness, so its
/// edge snaps to where the photo itself changes. Coefficients are solved on a reduced copy and applied at full size, so it stays
/// quick on large pictures.
enum EdgeRefiner {
    /// `mask` and `photo` may be any size; the result is an 8-bit grey picture the size of `photo`.
    static func refine(mask: CGImage, guide photo: CGImage) -> CGImage? {
        let w = photo.width, h = photo.height
        guard w >= 8, h >= 8, let guide = grey(photo, w, h), var p = grey(mask, w, h) else { return nil }
        // Vision is unsure in crowded scenes and leaves hazy half-transparent patches: make it decide first, then tidy the result.
        p = vDSP.clip(vDSP.multiply(1 / 0.1, vDSP.add(-0.45, p)), to: 0...1)
        tidy(&p, w, h)

        let step = max(1, Int((Double(max(w, h)) / 1600).rounded(.up)))
        let lw = max(8, w / step), lh = max(8, h / step)
        let radius = 6, eps: Float = 0.01

        let gl = resize(guide, w, h, lw, lh), pl = resize(p, w, h, lw, lh)
        let meanI = box(gl, lw, lh, radius), meanP = box(pl, lw, lh, radius)
        let corrIp = box(vDSP.multiply(gl, pl), lw, lh, radius)
        let corrI = box(vDSP.multiply(gl, gl), lw, lh, radius)
        let varI = vDSP.subtract(corrI, vDSP.multiply(meanI, meanI))
        let covIp = vDSP.subtract(corrIp, vDSP.multiply(meanI, meanP))
        let a = vDSP.divide(covIp, vDSP.add(eps, varI))
        let b = vDSP.subtract(meanP, vDSP.multiply(a, meanI))
        let meanA = resize(box(a, lw, lh, radius), lw, lh, w, h)
        let meanB = resize(box(b, lw, lh, radius), lw, lh, w, h)

        // q = a·I + b, then a gentle contrast curve so the border is crisp but still anti-aliased.
        var q = vDSP.add(vDSP.multiply(meanA, guide), meanB)
        q = vDSP.clip(q, to: 0...1)
        let lower: Float = 0.38, upper: Float = 0.62
        q = vDSP.clip(vDSP.multiply(1 / (upper - lower), vDSP.add(-lower, q)), to: 0...1)
        // Never let the refinement wander far from what Vision found: where Vision was sure, keep it.
        for i in 0..<q.count { if p[i] > 0.97 { q[i] = max(q[i], 0.85 + (p[i] - 0.97) * 5) } else if p[i] < 0.03 { q[i] = min(q[i], 0.15) } }
        let bytes = vDSP.floatingPointToInteger(vDSP.multiply(255, q), integerType: UInt8.self, rounding: .towardNearestInteger)
        return bytes.withUnsafeBytes { raw -> CGImage? in
            guard let provider = CGDataProvider(data: Data(raw) as CFData) else { return nil }
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                           shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// Fills small holes inside the subject and drops small stray specks, judged on a reduced copy (so it is quick and the size limits
    /// are the same for any picture). Large gaps (between arms, say) are left alone.
    private static func tidy(_ p: inout [Float], _ w: Int, _ h: Int) {
        let step = max(1, Int((Double(max(w, h)) / 700).rounded(.up)))
        let lw = max(8, w / step), lh = max(8, h / step)
        let small = resize(p, w, h, lw, lh)
        let total = lw * lh
        let limit = max(6, Int(Double(total) * 0.0008))
        var fillMap = [Float](repeating: 0, count: total)      // 1 where a hole is to be filled
        var speckMap = [Float](repeating: 0, count: total)     // 1 where a speck is to be removed

        func components(of wanted: Bool, borderCounts: Bool, mark: (Int) -> Void) {
            var seen = [Bool](repeating: false, count: total)
            var stack: [Int] = []
            for start in 0..<total where !seen[start] && (small[start] >= 0.5) == wanted {
                var members: [Int] = []
                var touchesBorder = false
                seen[start] = true
                stack.append(start)
                while let i = stack.popLast() {
                    members.append(i)
                    let x = i % lw, y = i / lw
                    if x == 0 || y == 0 || x == lw - 1 || y == lh - 1 { touchesBorder = true }
                    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < lw && ny < lh {
                        let n = ny * lw + nx
                        if !seen[n] && (small[n] >= 0.5) == wanted { seen[n] = true; stack.append(n) }
                    }
                }
                if members.count <= limit && !(touchesBorder && !borderCounts) { members.forEach(mark) }
            }
        }
        components(of: false, borderCounts: false) { fillMap[$0] = 1 }      // background pockets enclosed by the subject
        components(of: true, borderCounts: true) { speckMap[$0] = 1 }       // tiny bits of subject on their own
        let fillUp = resize(fillMap, lw, lh, w, h), speckUp = resize(speckMap, lw, lh, w, h)
        for i in 0..<p.count {
            if fillUp[i] > 0.5 { p[i] = max(p[i], 1) }
            if speckUp[i] > 0.5 { p[i] = 0 }
        }
    }

    private static func grey(_ image: CGImage, _ w: Int, _ h: Int) -> [Float]? {
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h)
        return vDSP.multiply(1.0 / 255, vDSP.integerToFloatingPoint(Array(bytes), floatingPointType: Float.self))
    }

    /// A box blur of radius `r` (edges repeat), as two running-sum passes: cost does not depend on the radius.
    private static func box(_ source: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var horizontal = [Float](repeating: 0, count: w * h)
        let norm = 1 / Float(2 * r + 1)
        source.withUnsafeBufferPointer { src in
            horizontal.withUnsafeMutableBufferPointer { dst in
                for y in 0..<h {
                    let row = y * w
                    var sum: Float = 0
                    for k in -r...r { sum += src[row + min(max(k, 0), w - 1)] }
                    for x in 0..<w {
                        dst[row + x] = sum * norm
                        sum += src[row + min(x + r + 1, w - 1)] - src[row + max(x - r, 0)]
                    }
                }
            }
        }
        var out = [Float](repeating: 0, count: w * h)
        horizontal.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for x in 0..<w {
                    var sum: Float = 0
                    for k in -r...r { sum += src[min(max(k, 0), h - 1) * w + x] }
                    for y in 0..<h {
                        dst[y * w + x] = sum * norm
                        sum += src[min(y + r + 1, h - 1) * w + x] - src[max(y - r, 0) * w + x]
                    }
                }
            }
        }
        return out
    }

    private static func resize(_ source: [Float], _ w: Int, _ h: Int, _ nw: Int, _ nh: Int) -> [Float] {
        if w == nw && h == nh { return source }
        var out = [Float](repeating: 0, count: nw * nh)
        var input = source
        input.withUnsafeMutableBufferPointer { ip in
            out.withUnsafeMutableBufferPointer { op in
                var s = vImage_Buffer(data: ip.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
                var d = vImage_Buffer(data: op.baseAddress, height: vImagePixelCount(nh), width: vImagePixelCount(nw), rowBytes: nw * 4)
                _ = vImageScale_PlanarF(&s, &d, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        return out
    }
}
