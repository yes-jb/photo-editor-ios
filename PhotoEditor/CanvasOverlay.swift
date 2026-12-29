import SwiftUI
import UIKit

/// 笔迹显示层。用 Canvas 按相对坐标绘制，和导出合成用同一套坐标换算。
struct StrokesCanvas: View {
    var strokes: [Stroke]
    var currentStroke: Stroke?
    var pixelatedImage: UIImage?

    var body: some View {
        Canvas { context, size in
            var all = strokes
            if let currentStroke { all.append(currentStroke) }
            for stroke in all {
                let path = Self.path(for: stroke, in: size)
                let lineWidth = CGFloat(stroke.lineWidthRelative) * size.width
                if stroke.isMosaic {
                    guard let pixelatedImage else { continue }
                    // 复制一份 GraphicsContext 再裁剪，避免裁剪影响后续笔迹
                    var layer = context
                    layer.clip(to: path.strokedPath(StrokeStyle(lineWidth: lineWidth,
                                                                lineCap: .round,
                                                                lineJoin: .round)))
                    layer.draw(Image(uiImage: pixelatedImage),
                               in: CGRect(origin: .zero, size: size))
                } else {
                    context.stroke(path,
                                   with: .color(stroke.color.swiftUIColor),
                                   style: StrokeStyle(lineWidth: lineWidth,
                                                      lineCap: .round,
                                                      lineJoin: .round))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private static func path(for stroke: Stroke, in size: CGSize) -> Path {
        var path = Path()
        guard let first = stroke.points.first else { return path }
        let start = CGPoint(x: first.x * size.width, y: first.y * size.height)
        path.move(to: start)
        if stroke.points.count == 1 {
            path.addLine(to: CGPoint(x: start.x + 0.01, y: start.y))
        } else {
            for point in stroke.points.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            }
        }
        return path
    }
}

/// 「换字」遮盖填充的显示层：上下采样色垂直渐变，与导出合成一致。
struct CoverPatchesView: View {
    var patches: [CoverPatch]
    var displaySize: CGSize

    var body: some View {
        ZStack {
            ForEach(patches) { patch in
                Rectangle()
                    .fill(LinearGradient(
                        gradient: Gradient(colors: [patch.topColor.swiftUIColor,
                                                    patch.bottomColor.swiftUIColor]),
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(width: patch.rect.width * displaySize.width,
                           height: patch.rect.height * displaySize.height)
                    .position(x: patch.rect.midX * displaySize.width,
                              y: patch.rect.midY * displaySize.height)
            }
        }
        .allowsHitTesting(false)
    }
}

/// 换字拖框时的选区框（相对坐标 rect，松手即生成填充）。
struct ReplaceSelectionOverlay: View {
    var rect: CGRect
    var displaySize: CGSize

    var body: some View {
        Rectangle()
            .fill(Color.accentColor.opacity(0.15))
            .overlay(
                Rectangle()
                    .stroke(Color.accentColor,
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
            .frame(width: rect.width * displaySize.width,
                   height: rect.height * displaySize.height)
            .position(x: rect.midX * displaySize.width,
                      y: rect.midY * displaySize.height)
            .allowsHitTesting(false)
    }
}

/// 单条文字的显示与拖动。position 为相对坐标中心点。
struct DraggableTextView: View {
    var item: TextItem
    var displaySize: CGSize
    var isSelected: Bool
    var isEditable: Bool
    var onSelect: () -> Void
    var onDragStart: () -> Void
    var onMove: (CGPoint) -> Void

    @State private var dragStartPosition: CGPoint?

    var body: some View {
        Text(item.text.isEmpty ? " " : item.text)
            .font(.system(size: CGFloat(item.fontSizeRelative) * displaySize.width,
                          weight: .semibold))
            .foregroundColor(item.color.swiftUIColor)
            .multilineTextAlignment(.center)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected && isEditable ? Color.accentColor : Color.clear,
                            style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            )
            .position(x: item.position.x * displaySize.width,
                      y: item.position.y * displaySize.height)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEditable else { return }
                        if dragStartPosition == nil {
                            dragStartPosition = item.position
                            onSelect()
                            onDragStart()
                        }
                        guard let start = dragStartPosition,
                              displaySize.width > 0, displaySize.height > 0 else { return }
                        let newPosition = CGPoint(
                            x: min(max(start.x + value.translation.width / displaySize.width, 0), 1),
                            y: min(max(start.y + value.translation.height / displaySize.height, 0), 1)
                        )
                        onMove(newPosition)
                    }
                    .onEnded { _ in
                        dragStartPosition = nil
                    }
            )
    }
}

/// 裁剪框：框外变暗、三分线、四角把手可拖、框内可整体移动。rect 为相对坐标。
struct CropOverlay: View {
    @Binding var rect: CGRect
    var displaySize: CGSize

    private let minSize: CGFloat = 0.08
    private let handleSize: CGFloat = 28

    var body: some View {
        let frame = CGRect(x: rect.minX * displaySize.width,
                           y: rect.minY * displaySize.height,
                           width: rect.width * displaySize.width,
                           height: rect.height * displaySize.height)
        ZStack {
            // 框外变暗（even-odd 填充）
            Path { path in
                path.addRect(CGRect(origin: .zero, size: displaySize))
                path.addRect(frame)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // 三分线
            Path { path in
                for i in 1...2 {
                    let x = frame.minX + frame.width * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: frame.minY))
                    path.addLine(to: CGPoint(x: x, y: frame.maxY))
                    let y = frame.minY + frame.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: frame.minX, y: y))
                    path.addLine(to: CGPoint(x: frame.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.5), lineWidth: 1)
            .allowsHitTesting(false)

            // 框内整体移动
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .gesture(moveGesture)

            // 边框
            Rectangle()
                .stroke(Color.white, lineWidth: 2)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)

            // 四角把手
            ForEach(Corner.allCases, id: \.self) { corner in
                Circle()
                    .fill(Color.white)
                    .frame(width: handleSize, height: handleSize)
                    .overlay(Circle().stroke(Color.black.opacity(0.25), lineWidth: 1))
                    .position(corner.point(in: frame))
                    .gesture(cornerGesture(corner))
            }
        }
    }

    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        func point(in frame: CGRect) -> CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: frame.minX, y: frame.minY)
            case .topRight: return CGPoint(x: frame.maxX, y: frame.minY)
            case .bottomLeft: return CGPoint(x: frame.minX, y: frame.maxY)
            case .bottomRight: return CGPoint(x: frame.maxX, y: frame.maxY)
            }
        }
    }

    @State private var dragStartRect: CGRect?

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStartRect == nil { dragStartRect = rect }
                guard let start = dragStartRect,
                      displaySize.width > 0, displaySize.height > 0 else { return }
                var newRect = start
                newRect.origin.x = min(max(start.minX + value.translation.width / displaySize.width, 0),
                                       1 - start.width)
                newRect.origin.y = min(max(start.minY + value.translation.height / displaySize.height, 0),
                                       1 - start.height)
                rect = newRect
            }
            .onEnded { _ in dragStartRect = nil }
    }

    private func cornerGesture(_ corner: Corner) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStartRect == nil { dragStartRect = rect }
                guard let start = dragStartRect,
                      displaySize.width > 0, displaySize.height > 0 else { return }
                let dx = value.translation.width / displaySize.width
                let dy = value.translation.height / displaySize.height
                var minX = start.minX, maxX = start.maxX
                var minY = start.minY, maxY = start.maxY
                switch corner {
                case .topLeft:
                    minX = min(max(start.minX + dx, 0), start.maxX - minSize)
                    minY = min(max(start.minY + dy, 0), start.maxY - minSize)
                case .topRight:
                    maxX = max(min(start.maxX + dx, 1), start.minX + minSize)
                    minY = min(max(start.minY + dy, 0), start.maxY - minSize)
                case .bottomLeft:
                    minX = min(max(start.minX + dx, 0), start.maxX - minSize)
                    maxY = max(min(start.maxY + dy, 1), start.minY + minSize)
                case .bottomRight:
                    maxX = max(min(start.maxX + dx, 1), start.minX + minSize)
                    maxY = max(min(start.maxY + dy, 1), start.minY + minSize)
                }
                rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            .onEnded { _ in dragStartRect = nil }
    }
}
