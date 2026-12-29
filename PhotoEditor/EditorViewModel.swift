import SwiftUI
import UIKit
import Photos

final class EditorViewModel: ObservableObject {

    // MARK: - 状态

    /// 当前底图（已正向化、scale = 1，尺寸即像素数）。裁剪会替换它。
    @Published private(set) var baseImage: UIImage?
    /// 调色后的预览图（缩小版），界面显示用。
    @Published private(set) var previewImage: UIImage?
    /// 预览图的整图马赛克版，马赛克笔迹区域内露出。
    @Published private(set) var pixelatedPreview: UIImage?

    @Published var texts: [TextItem] = []
    @Published var strokes: [Stroke] = []
    /// 「换字」的遮盖填充块，按创建顺序绘制（在笔迹之上、文字之下）。
    @Published var patches: [CoverPatch] = []
    /// 正在画的一笔（手指未抬起），画完并入 strokes。
    @Published var currentStroke: Stroke?
    @Published var adjustments = Adjustments() {
        didSet { refreshPreview() }
    }
    @Published var selectedTextID: UUID?
    @Published var cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
    @Published private(set) var canUndo = false

    private var undoStack: [EditorSnapshot] = []
    private let maxUndoCount = 30

    var hasImage: Bool { baseImage != nil }

    var selectedText: TextItem? {
        texts.first { $0.id == selectedTextID }
    }

    /// 最近一块换字填充，面板里的填充色微调作用在它身上。
    var lastPatch: CoverPatch? {
        patches.last
    }

    // MARK: - 选图 / 重置

    func setImage(_ image: UIImage) {
        baseImage = ImageProcessing.normalized(image)
        texts = []
        strokes = []
        patches = []
        currentStroke = nil
        selectedTextID = nil
        adjustments = Adjustments() // didSet 会刷新预览
        cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        undoStack = []
        canUndo = false
        refreshPreview()
    }

    private func refreshPreview() {
        guard let baseImage else {
            previewImage = nil
            pixelatedPreview = nil
            return
        }
        let small = ImageProcessing.downscaled(baseImage)
        let adjusted = ImageProcessing.adjusted(small, adjustments: adjustments)
        previewImage = adjusted
        pixelatedPreview = ImageProcessing.pixelated(adjusted)
    }

    // MARK: - 撤销

    /// 在任何一次修改之前调用，把当前状态压栈。
    func pushUndo() {
        undoStack.append(EditorSnapshot(baseImage: baseImage,
                                        texts: texts,
                                        strokes: strokes,
                                        patches: patches,
                                        adjustments: adjustments))
        if undoStack.count > maxUndoCount {
            undoStack.removeFirst(undoStack.count - maxUndoCount)
        }
        canUndo = true
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        baseImage = snapshot.baseImage
        texts = snapshot.texts
        strokes = snapshot.strokes
        patches = snapshot.patches
        currentStroke = nil
        selectedTextID = nil
        adjustments = snapshot.adjustments // didSet 刷新预览
        canUndo = !undoStack.isEmpty
        refreshPreview()
    }

    // MARK: - 文字

    func addText() {
        pushUndo()
        let item = TextItem(text: "双击编辑文字")
        texts.append(item)
        selectedTextID = item.id
    }

    func updateSelectedText(_ mutate: (inout TextItem) -> Void) {
        guard let index = texts.firstIndex(where: { $0.id == selectedTextID }) else { return }
        mutate(&texts[index])
    }

    func deleteSelectedText() {
        guard selectedTextID != nil else { return }
        pushUndo()
        texts.removeAll { $0.id == selectedTextID }
        selectedTextID = nil
    }

    // MARK: - 换字

    /// 框住旧文字后调用：采样背景色生成遮盖填充并压撤销栈。
    /// 返回填充块和建议的新文字颜色（框内原文字的墨色采样），失败返回 nil。
    /// 采样用调色后的预览图，填充色与当前显示/导出看到的背景一致。
    func addCoverPatch(relativeRect rect: CGRect) -> (patch: CoverPatch, inkColor: RGBAColor)? {
        guard let sampleSource = previewImage ?? baseImage else { return nil }
        // 框向外扩一点点，免得旧字笔画在框边缘露头
        let expanded = rect.insetBy(dx: -0.003, dy: -0.003)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard expanded.width > 0.01, expanded.height > 0.005 else { return nil }
        pushUndo()
        let sample = ImageProcessing.samplePatchColors(from: sampleSource,
                                                       relativeRect: expanded)
        let patch = CoverPatch(rect: expanded,
                               topColor: sample.topColor,
                               bottomColor: sample.bottomColor)
        patches.append(patch)
        return (patch, sample.inkColor)
    }

    /// 手动微调填充色（上下渐变收成纯色）。不单独压撤销栈：
    /// 换字整步（填充 + 新文字）共用 addCoverPatch 时的那一个快照，
    /// 一次撤销整步还原。
    func updatePatchFill(id: UUID, color: RGBAColor) {
        guard let index = patches.firstIndex(where: { $0.id == id }) else { return }
        patches[index].topColor = color
        patches[index].bottomColor = color
    }

    /// 填充色恢复为自动采样色。
    func restorePatchSampledFill(id: UUID) {
        guard let index = patches.firstIndex(where: { $0.id == id }) else { return }
        patches[index].topColor = patches[index].sampledTopColor
        patches[index].bottomColor = patches[index].sampledBottomColor
    }

    /// 输入框取消时撤掉刚生成的填充（撤销快照保留，撤销一次等于无事发生）。
    func removePatch(id: UUID) {
        patches.removeAll { $0.id == id }
    }

    /// 在填充块内居中放新文字。字号按框高估算，新文字太长时自动缩小到框宽内。
    /// 不压撤销栈，与填充共用同一步撤销。之后就是普通 TextItem，
    /// 可在文字工具里拖动、改色、改字号、删除。
    func addTextForPatch(_ patch: CoverPatch, text: String, color: RGBAColor) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let baseImage else { return }
        // fontSizeRelative 相对图宽：框高像素 = rect.height * 图高，
        // 字号取框高的约 72%，再除以图宽换算成相对值
        let aspect = Double(baseImage.size.height / baseImage.size.width)
        var fontSizeRelative = Double(patch.rect.height) * aspect * 0.72
        fontSizeRelative = min(max(fontSizeRelative, 0.02), 0.15)
        // 按估算字号量一下文字宽度，超出框宽就等比缩小（留 4% 边距）
        let font = UIFont.systemFont(ofSize: CGFloat(fontSizeRelative) * baseImage.size.width,
                                     weight: .semibold)
        let textWidth = (trimmed as NSString)
            .size(withAttributes: [.font: font]).width
        let boxWidth = patch.rect.width * baseImage.size.width * 0.96
        if textWidth > boxWidth, textWidth > 0 {
            fontSizeRelative *= Double(boxWidth / textWidth)
            fontSizeRelative = max(fontSizeRelative, 0.012)
        }
        let item = TextItem(
            text: trimmed,
            color: color,
            fontSizeRelative: fontSizeRelative,
            position: CGPoint(x: patch.rect.midX, y: patch.rect.midY)
        )
        texts.append(item)
        selectedTextID = item.id
    }

    // MARK: - 涂抹 / 马赛克

    func beginStroke(at point: CGPoint, color: RGBAColor, lineWidthRelative: Double, isMosaic: Bool) {
        pushUndo()
        currentStroke = Stroke(points: [point],
                               color: color,
                               lineWidthRelative: lineWidthRelative,
                               isMosaic: isMosaic)
    }

    func extendStroke(to point: CGPoint) {
        guard var stroke = currentStroke else { return }
        // 距离太近的点丢掉，避免点数爆炸
        if let last = stroke.points.last {
            let dx = point.x - last.x
            let dy = point.y - last.y
            if dx * dx + dy * dy < 0.000004 { return } // 相对坐标下约 0.2% 图宽
        }
        stroke.points.append(point)
        currentStroke = stroke
    }

    func endStroke() {
        guard let stroke = currentStroke else { return }
        if !stroke.points.isEmpty {
            strokes.append(stroke)
        }
        currentStroke = nil
    }

    // MARK: - 裁剪

    /// 应用裁剪：底图换成裁剪结果，已有文字/笔迹的相对坐标同步换算到新图，
    /// 这样裁剪前加的文字和涂抹不会错位（落在裁剪区外的部分自然被裁掉）。
    func applyCrop() {
        guard let baseImage,
              let cropped = ImageProcessing.cropped(baseImage, relativeRect: cropRect) else { return }
        pushUndo()
        let rect = cropRect
        texts = texts.map { item in
            var item = item
            item.position = CGPoint(x: (item.position.x - rect.minX) / rect.width,
                                    y: (item.position.y - rect.minY) / rect.height)
            item.fontSizeRelative /= Double(rect.width)
            return item
        }
        strokes = strokes.map { stroke in
            var stroke = stroke
            stroke.points = stroke.points.map {
                CGPoint(x: ($0.x - rect.minX) / rect.width,
                        y: ($0.y - rect.minY) / rect.height)
            }
            stroke.lineWidthRelative /= Double(rect.width)
            return stroke
        }
        patches = patches.compactMap { patch in
            var patch = patch
            let mapped = CGRect(
                x: (patch.rect.minX - rect.minX) / rect.width,
                y: (patch.rect.minY - rect.minY) / rect.height,
                width: patch.rect.width / rect.width,
                height: patch.rect.height / rect.height
            ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            // 填充块完全落在裁剪区外就丢弃，部分在内则保留交集部分
            guard !mapped.isNull, mapped.width > 0, mapped.height > 0 else { return nil }
            patch.rect = mapped
            return patch
        }
        self.baseImage = cropped
        cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        refreshPreview()
    }

    func resetCropRect() {
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    // MARK: - 导出合成（原图分辨率）

    /// 按底图原始像素尺寸合成：调色 → 笔迹 → 换字填充 → 文字。
    func exportImage() -> UIImage? {
        guard let baseImage else { return nil }
        let size = baseImage.size
        let adjusted = ImageProcessing.adjusted(baseImage, adjustments: adjustments)
        let pixelated = strokes.contains(where: { $0.isMosaic })
            ? ImageProcessing.pixelated(adjusted)
            : nil

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            adjusted.draw(in: CGRect(origin: .zero, size: size))

            for stroke in strokes {
                let path = Self.cgPath(for: stroke, in: size)
                let lineWidth = CGFloat(stroke.lineWidthRelative) * size.width
                if stroke.isMosaic, let pixelated {
                    cg.saveGState()
                    // 把笔迹描边转成填充区域做裁剪，只在笔迹内露出马赛克图
                    let clipPath = path.copy(strokingWithWidth: lineWidth,
                                             lineCap: .round,
                                             lineJoin: .round,
                                             miterLimit: 10)
                    cg.addPath(clipPath)
                    cg.clip()
                    pixelated.draw(in: CGRect(origin: .zero, size: size))
                    cg.restoreGState()
                } else {
                    cg.saveGState()
                    cg.addPath(path)
                    cg.setStrokeColor(stroke.color.uiColor.cgColor)
                    cg.setLineWidth(lineWidth)
                    cg.setLineCap(.round)
                    cg.setLineJoin(.round)
                    cg.strokePath()
                    cg.restoreGState()
                }
            }

            // 换字填充：上下采样色垂直渐变，按原图分辨率绘制
            for patch in patches {
                let patchRect = CGRect(x: patch.rect.minX * size.width,
                                       y: patch.rect.minY * size.height,
                                       width: patch.rect.width * size.width,
                                       height: patch.rect.height * size.height)
                cg.saveGState()
                cg.clip(to: patchRect)
                let colors = [patch.topColor.uiColor.cgColor,
                              patch.bottomColor.uiColor.cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                             colors: colors,
                                             locations: [0, 1]) {
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: patchRect.midX, y: patchRect.minY),
                        end: CGPoint(x: patchRect.midX, y: patchRect.maxY),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                    )
                } else {
                    cg.setFillColor(patch.topColor.uiColor.cgColor)
                    cg.fill(patchRect)
                }
                cg.restoreGState()
            }

            for item in texts where !item.text.isEmpty {
                let fontSize = CGFloat(item.fontSizeRelative) * size.width
                let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: item.color.uiColor,
                    .paragraphStyle: paragraph
                ]
                let text = item.text as NSString
                // 宽度给足整图宽，中心点对齐存储的相对位置
                let textSize = text.size(withAttributes: attributes)
                let drawRect = CGRect(
                    x: item.position.x * size.width - size.width / 2,
                    y: item.position.y * size.height - textSize.height / 2,
                    width: size.width,
                    height: textSize.height
                )
                text.draw(in: drawRect, withAttributes: attributes)
            }
        }
    }

    private static func cgPath(for stroke: Stroke, in size: CGSize) -> CGPath {
        let path = CGMutablePath()
        guard let first = stroke.points.first else { return path }
        let start = CGPoint(x: first.x * size.width, y: first.y * size.height)
        path.move(to: start)
        if stroke.points.count == 1 {
            // 单点也画出一个圆点
            path.addLine(to: CGPoint(x: start.x + 0.01, y: start.y))
        } else {
            for point in stroke.points.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            }
        }
        return path
    }

    // MARK: - 保存到相册

    /// 只申请「添加」权限（addOnly），不需要读取整个相册。
    func saveToPhotos(completion: @escaping (Bool, String) -> Void) {
        guard let image = exportImage() else {
            completion(false, "还没有图片可保存")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    completion(false, "没有相册写入权限，请到「设置 → 隐私 → 照片」里允许本 App 添加照片")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, error in
                DispatchQueue.main.async {
                    if success {
                        completion(true, "已保存到相册")
                    } else {
                        completion(false, "保存失败：\(error?.localizedDescription ?? "未知错误")")
                    }
                }
            }
        }
    }
}
