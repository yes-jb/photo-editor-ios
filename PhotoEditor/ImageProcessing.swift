import UIKit
import CoreImage

/// 全部图像处理都在本机完成，不联网、不上传。
enum ImageProcessing {

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 把带 EXIF 方向的照片重绘成正向、scale = 1 的图，后续所有坐标都以像素为准。
    static func normalized(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up && image.scale == 1 {
            return image
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    /// 生成预览用的缩小图（最长边 maxDimension），调色滑杆拖动时只处理小图，保证流畅。
    static func downscaled(_ image: UIImage, maxDimension: CGFloat = 1600) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension else { return image }
        let scale = maxDimension / longest
        let newSize = CGSize(width: (image.size.width * scale).rounded(),
                             height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// 亮度/对比度/饱和度（CIColorControls）。
    static func adjusted(_ image: UIImage, adjustments: Adjustments) -> UIImage {
        if adjustments.isIdentity { return image }
        guard let cgImage = image.cgImage,
              let filter = CIFilter(name: "CIColorControls") else { return image }
        let input = CIImage(cgImage: cgImage)
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(adjustments.brightness, forKey: kCIInputBrightnessKey)
        filter.setValue(adjustments.contrast, forKey: kCIInputContrastKey)
        filter.setValue(adjustments.saturation, forKey: kCIInputSaturationKey)
        guard let output = filter.outputImage,
              let rendered = ciContext.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: rendered)
    }

    /// 整图马赛克版本。涂抹时只在笔迹区域内露出这张图（显示端用 Canvas 裁剪，导出端用 CGContext 裁剪）。
    static func pixelated(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage,
              let filter = CIFilter(name: "CIPixellate") else { return image }
        let input = CIImage(cgImage: cgImage)
        // 马赛克块大小随图宽走，大图块也大，效果一致
        let blockSize = max(8.0, Double(image.size.width) / 60.0)
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(blockSize, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: input.extent.midX, y: input.extent.midY), forKey: kCIInputCenterKey)
        guard let output = filter.outputImage,
              let rendered = ciContext.createCGImage(output.cropped(to: input.extent),
                                                     from: input.extent) else { return image }
        return UIImage(cgImage: rendered)
    }

    /// 「换字」采样结果：填充渐变的上下色 + 框内原文字的墨色。
    struct PatchSample {
        var topColor: RGBAColor
        var bottomColor: RGBAColor
        var inkColor: RGBAColor
    }

    /// 为一块换字遮盖采样颜色。rect 为相对坐标（0~1）。
    /// 填充色取框外紧邻上下边缘像素的逐通道中位色（中位数抗干扰，边缘压到
    /// 其他笔画也不容易偏色），上下两色做垂直渐变，贴合带渐变的背景；
    /// 墨色取框内与背景反差大的像素的中位色（背景亮取深色像素，背景暗取
    /// 浅色像素），作为新文字的默认颜色。采样失败时回退白底黑字。
    static func samplePatchColors(from image: UIImage, relativeRect rect: CGRect) -> PatchSample {
        let fallback = PatchSample(topColor: .white, bottomColor: .white, inkColor: .black)
        guard let cgImage = image.cgImage else { return fallback }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return fallback }

        // 把图绘入 RGBA 位图缓冲逐像素读。CGContext 原点在左下，先翻转
        // 坐标系，使缓冲第 0 行对应图片顶部，之后按左上原点读像素。
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let drew: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return fallback }

        func colorAt(x: Int, y: Int) -> RGBAColor {
            let cx = min(max(x, 0), width - 1)
            let cy = min(max(y, 0), height - 1)
            let offset = cy * bytesPerRow + cx * 4
            return RGBAColor(red: Double(pixels[offset]) / 255,
                             green: Double(pixels[offset + 1]) / 255,
                             blue: Double(pixels[offset + 2]) / 255)
        }

        func medianColor(_ colors: [RGBAColor]) -> RGBAColor? {
            guard !colors.isEmpty else { return nil }
            func median(_ values: [Double]) -> Double {
                let sorted = values.sorted()
                return sorted[sorted.count / 2]
            }
            return RGBAColor(red: median(colors.map { $0.red }),
                             green: median(colors.map { $0.green }),
                             blue: median(colors.map { $0.blue }))
        }

        func luminance(_ color: RGBAColor) -> Double {
            0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
        }

        // 框的像素范围
        let x0 = min(max(Int(rect.minX * CGFloat(width)), 0), width - 1)
        let x1 = min(max(Int(rect.maxX * CGFloat(width)) - 1, x0), width - 1)
        let y0 = min(max(Int(rect.minY * CGFloat(height)), 0), height - 1)
        let y1 = min(max(Int(rect.maxY * CGFloat(height)) - 1, y0), height - 1)

        // 填充色：框外紧邻的上下边缘行 + 左右边缘列的上下半段。
        // 框贴到图片边缘时退回框内边缘行/列，靠中位数抗文字笔画干扰。
        let margin = max(1, min(4, min(width, height) / 200))
        let topY = y0 > margin ? y0 - margin : y0
        let bottomY = y1 < height - 1 - margin ? y1 + margin : y1
        let leftX = x0 > margin ? x0 - margin : x0
        let rightX = x1 < width - 1 - margin ? x1 + margin : x1
        let stepX = max(1, (x1 - x0) / 120)
        let stepY = max(1, (y1 - y0) / 120)
        let midY = (y0 + y1) / 2

        var topSamples: [RGBAColor] = []
        var bottomSamples: [RGBAColor] = []
        for x in stride(from: x0, through: x1, by: stepX) {
            topSamples.append(colorAt(x: x, y: topY))
            bottomSamples.append(colorAt(x: x, y: bottomY))
        }
        for y in stride(from: y0, through: y1, by: stepY) {
            if y <= midY {
                topSamples.append(colorAt(x: leftX, y: y))
                topSamples.append(colorAt(x: rightX, y: y))
            } else {
                bottomSamples.append(colorAt(x: leftX, y: y))
                bottomSamples.append(colorAt(x: rightX, y: y))
            }
        }
        let topColor = medianColor(topSamples) ?? .white
        let bottomColor = medianColor(bottomSamples) ?? topColor

        // 墨色：框内与背景反差大的像素。背景亮取深色、背景暗取浅色。
        let backgroundLuminance = (luminance(topColor) + luminance(bottomColor)) / 2
        let backgroundIsLight = backgroundLuminance > 0.5
        var inkCandidates: [RGBAColor] = []
        var darkest: RGBAColor?
        var lightest: RGBAColor?
        for y in stride(from: y0, through: y1, by: stepY) {
            for x in stride(from: x0, through: x1, by: stepX) {
                let color = colorAt(x: x, y: y)
                let lum = luminance(color)
                if darkest == nil || lum < luminance(darkest!) { darkest = color }
                if lightest == nil || lum > luminance(lightest!) { lightest = color }
                let isInkCandidate = backgroundIsLight
                    ? lum < backgroundLuminance - 0.25
                    : lum > backgroundLuminance + 0.25
                if isInkCandidate {
                    inkCandidates.append(color)
                }
            }
        }
        var inkColor = medianColor(inkCandidates)
            ?? (backgroundIsLight ? darkest : lightest)
            ?? (backgroundIsLight ? RGBAColor.black : RGBAColor.white)
        // 采样墨色与背景太接近时回退黑/白，保证新文字看得清
        if abs(luminance(inkColor) - backgroundLuminance) < 0.2 {
            inkColor = backgroundIsLight ? .black : .white
        }

        return PatchSample(topColor: topColor, bottomColor: bottomColor, inkColor: inkColor)
    }

    /// 按相对坐标裁剪（rect 为 0~1 相对底图）。
    static func cropped(_ image: UIImage, relativeRect rect: CGRect) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let pixelRect = CGRect(
            x: (rect.minX * image.size.width).rounded(),
            y: (rect.minY * image.size.height).rounded(),
            width: (rect.width * image.size.width).rounded(),
            height: (rect.height * image.size.height).rounded()
        ).intersection(CGRect(origin: .zero, size: image.size))
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let croppedCG = cgImage.cropping(to: pixelRect) else { return nil }
        return UIImage(cgImage: croppedCG)
    }
}
