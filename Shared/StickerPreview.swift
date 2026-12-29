import UIKit
import ImageIO

enum StickerPreview {
    // 只对小图做抽帧。拖到聊天窗口时使用磁盘中的完整文件。
    static func image(at url: URL, side: Int, animate: Bool = true, limit: Int = 24) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return make(source, side: side, animate: animate, limit: limit)
    }

    static func make(_ source: CGImageSource, side: Int, animate: Bool, limit: Int = 24) -> UIImage? {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        let step = animate ? max(1, (count + limit - 1) / limit) : count
        var frames: [UIImage] = []
        var duration = 0.0
        for index in stride(from: 0, to: count, by: step) {
            if Task.isCancelled { return nil }
            guard let frame = autoreleasepool(invoking: {
                CGImageSourceCreateThumbnailAtIndex(source, index, options)
            }) else { return nil }
            frames.append(UIImage(cgImage: frame))
            let metadata = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = metadata?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            if let delay = gif?[kCGImagePropertyGIFDelayTime] as? Double {
                duration += delay * Double(min(step, count - index))
            }
        }
        if frames.count == 1 { return frames[0] }
        return UIImage.animatedImage(with: frames, duration: duration)
    }
}
