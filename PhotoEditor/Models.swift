import SwiftUI
import UIKit

/// 编辑工具类型
enum EditorTool: String, CaseIterable, Identifiable {
    case text
    case replaceText
    case brush
    case mosaic
    case crop
    case adjust

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "文字"
        case .replaceText: return "换字"
        case .brush: return "涂抹"
        case .mosaic: return "马赛克"
        case .crop: return "裁剪"
        case .adjust: return "调色"
        }
    }

    var systemImage: String {
        switch self {
        case .text: return "textformat"
        case .replaceText: return "rectangle.and.pencil.and.ellipsis"
        case .brush: return "paintbrush.pointed"
        case .mosaic: return "square.grid.3x3.fill"
        case .crop: return "crop"
        case .adjust: return "slider.horizontal.3"
        }
    }
}

/// 颜色分量存储，避免在模型里直接持有 SwiftUI Color（导出时需要 UIColor）。
struct RGBAColor: Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }

    var uiColor: UIColor {
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }

    static let white = RGBAColor(red: 1, green: 1, blue: 1)
    static let black = RGBAColor(red: 0, green: 0, blue: 0)
    static let red = RGBAColor(red: 1, green: 0.23, blue: 0.19)
}

/// 一条文字。position 为相对坐标（0~1，文字中心点，相对当前底图宽高），
/// fontSizeRelative 为字号占图片宽度的比例，导出时乘以原图宽度，保证任意分辨率下比例一致。
struct TextItem: Identifiable, Equatable {
    var id = UUID()
    var text: String
    var color: RGBAColor = .white
    var fontSizeRelative: Double = 0.06
    var position: CGPoint = CGPoint(x: 0.5, y: 0.5)
}

/// 一笔涂抹/马赛克。points 为相对坐标（0~1），lineWidthRelative 为笔宽占图片宽度的比例。
struct Stroke: Identifiable, Equatable {
    var id = UUID()
    var points: [CGPoint] = []
    var color: RGBAColor = .red
    var lineWidthRelative: Double = 0.012
    var isMosaic: Bool = false
}

/// 一块「换字」遮盖填充。rect 为相对坐标（0~1），topColor/bottomColor 为
/// 上下渐变填充色（默认取框上下边缘像素的采样中位色），sampledTopColor/
/// sampledBottomColor 保存自动采样结果，用户手动改色后可一键恢复。
struct CoverPatch: Identifiable, Equatable {
    var id = UUID()
    var rect: CGRect
    var topColor: RGBAColor
    var bottomColor: RGBAColor
    var sampledTopColor: RGBAColor
    var sampledBottomColor: RGBAColor

    init(rect: CGRect, topColor: RGBAColor, bottomColor: RGBAColor) {
        self.rect = rect
        self.topColor = topColor
        self.bottomColor = bottomColor
        self.sampledTopColor = topColor
        self.sampledBottomColor = bottomColor
    }

    /// 当前填充是否为用户手动改过的纯色（上下同色且与采样不同）。
    var isManuallyColored: Bool {
        topColor != sampledTopColor || bottomColor != sampledBottomColor
    }
}

/// 调色参数，对应 CIColorControls。
struct Adjustments: Equatable {
    var brightness: Double = 0      // -0.5 ~ 0.5
    var contrast: Double = 1        // 0.5 ~ 1.5
    var saturation: Double = 1      // 0 ~ 2

    var isIdentity: Bool {
        brightness == 0 && contrast == 1 && saturation == 1
    }
}

/// 撤销快照：底图引用 + 全部叠加层状态。UIImage 是引用类型，快照之间共享像素数据，内存开销小。
struct EditorSnapshot {
    var baseImage: UIImage?
    var texts: [TextItem]
    var strokes: [Stroke]
    var patches: [CoverPatch]
    var adjustments: Adjustments
}
