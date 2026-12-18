import DesignSystem
import StudioEngine
import SwiftUI

/// The crop box over the preview: drag its corners, edges or middle. Shift keeps the shape, Option resizes about the middle.
struct StudioCropOverlay: View {
    @ObservedObject var document: StudioDocument
    @State private var start: CGRect?

    private let reach: CGFloat = 28

    var body: some View {
        GeometryReader { proxy in
            let video = fitted(in: proxy.size)
            let crop = document.activeLook.crop
            let box = CGRect(x: video.minX + crop.minX * video.width, y: video.minY + crop.minY * video.height,
                             width: crop.width * video.width, height: crop.height * video.height)
            ZStack(alignment: .topLeading) {
                // What is cut off, dimmed.
                Path { path in path.addRect(video); path.addRect(box) }.fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                thirds(box).stroke(Color.white.opacity(start == nil ? 0.25 : 0.6), lineWidth: 1).allowsHitTesting(false)
                Rectangle().stroke(Color.white, lineWidth: 2).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                    .allowsHitTesting(false)
                Color.clear.frame(width: max(0, box.width), height: max(0, box.height)).contentShape(Rectangle())
                    .offset(x: box.minX, y: box.minY).gesture(drag(.move, video)).accessibilityLabel("Move the crop box")
                ForEach(Array(handles(box).enumerated()), id: \.offset) { _, item in
                    handleShape(item.handle)
                        .frame(width: reach, height: reach).contentShape(Rectangle())
                        .offset(x: item.point.x - reach / 2, y: item.point.y - reach / 2)
                        .gesture(drag(item.handle, video))
                        .accessibilityLabel("Crop handle")
                }
                Text(sizeText(crop)).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(.black.opacity(0.75)))
                    .offset(x: box.minX + 6, y: box.minY + 6).allowsHitTesting(false)
            }
        }
    }

    /// Where the picture is inside the view: as large as fits, in the middle, as the player shows it.
    private func fitted(in size: CGSize) -> CGRect {
        let shown = document.videoCanvasWhileCropping
        guard shown.width > 0, shown.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / shown.width, size.height / shown.height)
        let width = shown.width * scale, height = shown.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func sizeText(_ crop: CGRect) -> String {
        let shown = document.videoCanvasWhileCropping
        return "\(Int((crop.width * shown.width).rounded())) × \(Int((crop.height * shown.height).rounded()))"
    }

    private func thirds(_ box: CGRect) -> Path {
        Path { path in
            for third in [1.0 / 3, 2.0 / 3] {
                path.move(to: CGPoint(x: box.minX + box.width * third, y: box.minY)); path.addLine(to: CGPoint(x: box.minX + box.width * third, y: box.maxY))
                path.move(to: CGPoint(x: box.minX, y: box.minY + box.height * third)); path.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * third))
            }
        }
    }

    private func handles(_ box: CGRect) -> [(handle: CropDrag.Handle, point: CGPoint)] {
        [(.topLeft, CGPoint(x: box.minX, y: box.minY)), (.top, CGPoint(x: box.midX, y: box.minY)), (.topRight, CGPoint(x: box.maxX, y: box.minY)),
         (.right, CGPoint(x: box.maxX, y: box.midY)), (.bottomRight, CGPoint(x: box.maxX, y: box.maxY)), (.bottom, CGPoint(x: box.midX, y: box.maxY)),
         (.bottomLeft, CGPoint(x: box.minX, y: box.maxY)), (.left, CGPoint(x: box.minX, y: box.midY))]
    }

    private func handleShape(_ handle: CropDrag.Handle) -> some View {
        let flat = handle == .top || handle == .bottom, tall = handle == .left || handle == .right
        return RoundedRectangle(cornerRadius: 2).fill(Color.white).shadow(color: .black.opacity(0.5), radius: 1.5)
            .frame(width: flat ? 22 : (tall ? 5 : 11), height: tall ? 22 : (flat ? 5 : 11))
    }

    private func drag(_ handle: CropDrag.Handle, _ video: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                let from = start ?? document.activeLook.crop
                start = from
                let flags = NSEvent.modifierFlags
                let keep = flags.contains(.shift) || document.cropKeepsShape
                let rect = CropDrag.apply(from, handle: handle, dx: value.translation.width / max(video.width, 1), dy: value.translation.height / max(video.height, 1),
                                          aspect: keep ? from.width / max(from.height, 0.0001) : nil, fromCenter: flags.contains(.option))
                document.setCrop(rect)
            }
            .onEnded { _ in start = nil }
    }
}
