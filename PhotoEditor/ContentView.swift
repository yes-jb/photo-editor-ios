import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var viewModel = EditorViewModel()
    @State private var tool: EditorTool = .text
    @State private var showingPicker = false
    @State private var shareItem: ShareItem?
    @State private var alertMessage = ""
    @State private var showingAlert = false

    // 画笔设置（界面状态，不进撤销栈）
    @State private var brushColor: Color = .red
    @State private var brushWidth: Double = 0.012
    @State private var mosaicWidth: Double = 0.05

    // 换字状态：拖框选区、待输入新文字的填充块、输入框内容
    @State private var replaceDragStart: CGPoint?
    @State private var replaceDragRect: CGRect?
    @State private var pendingPatch: CoverPatch?
    @State private var replaceNewText = ""
    @State private var replaceTextColor: Color = .black

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                canvasArea
                    .sheet(item: $pendingPatch) { patch in
                        replaceTextSheet(patch: patch)
                    }
                if viewModel.hasImage {
                    Divider()
                    toolPanel
                    Divider()
                    toolBar
                }
            }
            .navigationTitle("修图工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 16) {
                        Button {
                            showingPicker = true
                        } label: {
                            Image(systemName: "photo.on.rectangle")
                        }
                        Button {
                            viewModel.undo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .disabled(!viewModel.canUndo)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 16) {
                        Button {
                            share()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .disabled(!viewModel.hasImage)
                        Button("保存") {
                            save()
                        }
                        .disabled(!viewModel.hasImage)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showingPicker) {
            PhotoPicker { image in
                viewModel.setImage(image)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.image])
        }
        .alert(Text(alertMessage), isPresented: $showingAlert) {
            Button("好", role: .cancel) {}
        }
    }

    // MARK: - 画布区

    private var canvasArea: some View {
        GeometryReader { geometry in
            if let preview = viewModel.previewImage {
                let displaySize = fitSize(imageSize: preview.size, in: geometry.size)
                ZStack {
                    Color.black.opacity(0.9)
                    ZStack {
                        Image(uiImage: preview)
                            .resizable()
                            .frame(width: displaySize.width, height: displaySize.height)

                        StrokesCanvas(strokes: viewModel.strokes,
                                      currentStroke: viewModel.currentStroke,
                                      pixelatedImage: viewModel.pixelatedPreview)
                            .frame(width: displaySize.width, height: displaySize.height)

                        CoverPatchesView(patches: viewModel.patches,
                                         displaySize: displaySize)
                            .frame(width: displaySize.width, height: displaySize.height)

                        ForEach(viewModel.texts) { item in
                            DraggableTextView(
                                item: item,
                                displaySize: displaySize,
                                isSelected: item.id == viewModel.selectedTextID,
                                isEditable: tool == .text,
                                onSelect: { viewModel.selectedTextID = item.id },
                                onDragStart: { viewModel.pushUndo() },
                                onMove: { newPosition in
                                    viewModel.updateSelectedText { $0.position = newPosition }
                                }
                            )
                            .allowsHitTesting(tool == .text)
                        }

                        if tool == .crop {
                            CropOverlay(rect: $viewModel.cropRect, displaySize: displaySize)
                                .frame(width: displaySize.width, height: displaySize.height)
                        }

                        if tool == .brush || tool == .mosaic {
                            Rectangle()
                                .fill(Color.clear)
                                .contentShape(Rectangle())
                                .frame(width: displaySize.width, height: displaySize.height)
                                .gesture(drawGesture(displaySize: displaySize))
                        }

                        if tool == .replaceText {
                            if let replaceDragRect {
                                ReplaceSelectionOverlay(rect: replaceDragRect,
                                                        displaySize: displaySize)
                                    .frame(width: displaySize.width, height: displaySize.height)
                            }
                            Rectangle()
                                .fill(Color.clear)
                                .contentShape(Rectangle())
                                .frame(width: displaySize.width, height: displaySize.height)
                                .gesture(replaceGesture(displaySize: displaySize))
                        }
                    }
                    .frame(width: displaySize.width, height: displaySize.height)
                    .clipped()
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 56))
                        .foregroundColor(.secondary)
                    Text("选一张图片开始修图")
                        .foregroundColor(.secondary)
                    Button("从相册选图") {
                        showingPicker = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
    }

    private func fitSize(imageSize: CGSize, in container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width,
                        container.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    private func drawGesture(displaySize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard displaySize.width > 0, displaySize.height > 0 else { return }
                let point = CGPoint(
                    x: min(max(value.location.x / displaySize.width, 0), 1),
                    y: min(max(value.location.y / displaySize.height, 0), 1)
                )
                if viewModel.currentStroke == nil {
                    viewModel.beginStroke(
                        at: point,
                        color: RGBAColor(brushColor),
                        lineWidthRelative: tool == .mosaic ? mosaicWidth : brushWidth,
                        isMosaic: tool == .mosaic
                    )
                } else {
                    viewModel.extendStroke(to: point)
                }
            }
            .onEnded { _ in
                viewModel.endStroke()
            }
    }

    /// 换字拖框：拖出矩形框住旧文字，松手生成遮盖填充并弹出输入框。
    private func replaceGesture(displaySize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard displaySize.width > 0, displaySize.height > 0 else { return }
                let point = CGPoint(
                    x: min(max(value.location.x / displaySize.width, 0), 1),
                    y: min(max(value.location.y / displaySize.height, 0), 1)
                )
                if replaceDragStart == nil {
                    replaceDragStart = point
                }
                guard let start = replaceDragStart else { return }
                replaceDragRect = CGRect(
                    x: min(start.x, point.x),
                    y: min(start.y, point.y),
                    width: abs(point.x - start.x),
                    height: abs(point.y - start.y)
                )
            }
            .onEnded { _ in
                let rect = replaceDragRect
                replaceDragStart = nil
                replaceDragRect = nil
                // 框太小多半是误触，不生成填充
                guard let rect, rect.width >= 0.03, rect.height >= 0.012,
                      let result = viewModel.addCoverPatch(relativeRect: rect) else { return }
                replaceNewText = ""
                replaceTextColor = result.inkColor.swiftUIColor
                pendingPatch = result.patch
            }
    }

    // MARK: - 工具栏与面板

    private var toolBar: some View {
        HStack {
            ForEach(EditorTool.allCases) { item in
                Button {
                    tool = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 20))
                        Text(item.title)
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundColor(tool == item ? .accentColor : .secondary)
                }
            }
        }
        .background(Color(UIColor.systemBackground))
    }

    @ViewBuilder
    private var toolPanel: some View {
        Group {
            switch tool {
            case .text: textPanel
            case .replaceText: replacePanel
            case .brush: brushPanel
            case .mosaic: mosaicPanel
            case .crop: cropPanel
            case .adjust: adjustPanel
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 96)
    }

    private var textPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    viewModel.addText()
                } label: {
                    Label("添加文字", systemImage: "plus")
                }
                Spacer()
                if viewModel.selectedText != nil {
                    Button(role: .destructive) {
                        viewModel.deleteSelectedText()
                    } label: {
                        Label("删除选中", systemImage: "trash")
                    }
                }
            }
            if viewModel.selectedText != nil {
                HStack(spacing: 12) {
                    TextField("输入文字", text: selectedTextBinding, onEditingChanged: { editing in
                        if editing { viewModel.pushUndo() }
                    })
                    .textFieldStyle(.roundedBorder)
                    ColorPicker("", selection: selectedTextColorBinding, supportsOpacity: false)
                        .labelsHidden()
                }
                HStack {
                    Text("字号")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Slider(value: selectedTextFontSizeBinding, in: 0.02...0.15) { editing in
                        if editing { viewModel.pushUndo() }
                    }
                }
                Text("拖动图片上的文字可以移动位置")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                Text("点「添加文字」，或点选图片上已有的文字进行编辑")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var replacePanel: some View {
        VStack(spacing: 10) {
            Text("拖框框住旧文字，松手自动盖住并输入新字")
                .font(.caption)
                .foregroundColor(.secondary)
            if let patch = viewModel.lastPatch {
                HStack(spacing: 12) {
                    ColorPicker("填充色", selection: patchFillBinding(id: patch.id),
                                supportsOpacity: false)
                    if patch.isManuallyColored {
                        Button("恢复自动采样") {
                            viewModel.restorePatchSampledFill(id: patch.id)
                        }
                        .font(.caption)
                    }
                }
                Text("填充色默认取框边缘的背景色，可手动微调最近一块")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    /// 换字后弹出的输入框：填新文字、微调填充色和文字颜色。
    private func replaceTextSheet(patch: CoverPatch) -> some View {
        NavigationView {
            Form {
                Section(header: Text("新文字")) {
                    TextField("输入新文字（留空则只盖住旧字）", text: $replaceNewText)
                    ColorPicker("文字颜色", selection: $replaceTextColor,
                                supportsOpacity: false)
                }
                Section(header: Text("填充")) {
                    ColorPicker("填充色", selection: patchFillBinding(id: patch.id),
                                supportsOpacity: false)
                    if viewModel.patches.first(where: { $0.id == patch.id })?
                        .isManuallyColored == true {
                        Button("恢复自动采样色") {
                            viewModel.restorePatchSampledFill(id: patch.id)
                        }
                    }
                }
            }
            .navigationTitle("换字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        viewModel.removePatch(id: patch.id)
                        pendingPatch = nil
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("确定") {
                        if let current = viewModel.patches.first(where: { $0.id == patch.id }) {
                            viewModel.addTextForPatch(current,
                                                      text: replaceNewText,
                                                      color: RGBAColor(replaceTextColor))
                        }
                        pendingPatch = nil
                        // 切到文字工具，新文字已选中，可直接拖动/改字号
                        if !replaceNewText.trimmingCharacters(in: .whitespaces).isEmpty {
                            tool = .text
                        }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(true)
    }

    /// 某块填充的填充色绑定（手动改色收成纯色，采样渐变可恢复）。
    private func patchFillBinding(id: UUID) -> Binding<Color> {
        Binding(
            get: {
                viewModel.patches.first(where: { $0.id == id })?
                    .topColor.swiftUIColor ?? .white
            },
            set: { newValue in
                viewModel.updatePatchFill(id: id, color: RGBAColor(newValue))
            }
        )
    }

    private var brushPanel: some View {
        VStack(spacing: 10) {
            HStack {
                ColorPicker("画笔颜色", selection: $brushColor, supportsOpacity: false)
                Spacer()
                Circle()
                    .fill(brushColor)
                    .frame(width: max(6, CGFloat(brushWidth) * 300),
                           height: max(6, CGFloat(brushWidth) * 300))
            }
            HStack {
                Text("粗细")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Slider(value: $brushWidth, in: 0.003...0.05)
            }
            Text("在图片上手指滑动即可涂抹")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private var mosaicPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Text("马赛克笔宽")
                Spacer()
            }
            HStack {
                Text("粗细")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Slider(value: $mosaicWidth, in: 0.015...0.12)
            }
            Text("在需要遮挡的区域滑动涂抹")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private var cropPanel: some View {
        VStack(spacing: 12) {
            Text("拖动四角调整裁剪范围，拖动框内可整体移动")
                .font(.caption)
                .foregroundColor(.secondary)
            HStack(spacing: 16) {
                Button("全图") {
                    viewModel.resetCropRect()
                }
                .buttonStyle(.bordered)
                Button("应用裁剪") {
                    viewModel.applyCrop()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var adjustPanel: some View {
        VStack(spacing: 8) {
            adjustmentRow(title: "亮度",
                          value: adjustmentBinding(\.brightness),
                          range: -0.5...0.5)
            adjustmentRow(title: "对比度",
                          value: adjustmentBinding(\.contrast),
                          range: 0.5...1.5)
            adjustmentRow(title: "饱和度",
                          value: adjustmentBinding(\.saturation),
                          range: 0...2)
            Button("重置调色") {
                viewModel.pushUndo()
                viewModel.adjustments = Adjustments()
            }
            .font(.caption)
        }
    }

    /// 调色滑杆的显式绑定（不用 Binding 动态成员，兼容性更稳）。
    private func adjustmentBinding(_ keyPath: WritableKeyPath<Adjustments, Double>) -> Binding<Double> {
        Binding(
            get: { viewModel.adjustments[keyPath: keyPath] },
            set: { viewModel.adjustments[keyPath: keyPath] = $0 }
        )
    }

    private func adjustmentRow(title: String,
                               value: Binding<Double>,
                               range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .frame(width: 44, alignment: .leading)
            Slider(value: value, in: range) { editing in
                if editing { viewModel.pushUndo() }
            }
        }
    }

    // MARK: - 选中文字的绑定

    private var selectedTextBinding: Binding<String> {
        Binding(
            get: { viewModel.selectedText?.text ?? "" },
            set: { newValue in viewModel.updateSelectedText { $0.text = newValue } }
        )
    }

    private var selectedTextColorBinding: Binding<Color> {
        Binding(
            get: { viewModel.selectedText?.color.swiftUIColor ?? .white },
            set: { newValue in viewModel.updateSelectedText { $0.color = RGBAColor(newValue) } }
        )
    }

    private var selectedTextFontSizeBinding: Binding<Double> {
        Binding(
            get: { viewModel.selectedText?.fontSizeRelative ?? 0.06 },
            set: { newValue in viewModel.updateSelectedText { $0.fontSizeRelative = newValue } }
        )
    }

    // MARK: - 保存 / 分享

    private func save() {
        viewModel.saveToPhotos { _, message in
            alertMessage = message
            showingAlert = true
        }
    }

    private func share() {
        if let image = viewModel.exportImage() {
            shareItem = ShareItem(image: image)
        }
    }
}
