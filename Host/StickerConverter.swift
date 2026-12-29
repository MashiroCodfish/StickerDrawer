// Adapted from Shiiru's StickerConverter, Copyright 2026 Alan Ye, GPL-2.0-or-later.
// Modified 2026-12-29 for GIF export and bounded sticker previews.
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UIKit
import Lottie
import TDLibKit
import Compression

enum ConversionError: LocalizedError {
    case download, decode, encode
    var errorDescription: String? {
        switch self {
        case .download: return L10n.string("error.downloadIncomplete")
        case .decode: return L10n.string("error.decodeFailed")
        case .encode: return L10n.string("error.encodeFailed")
        }
    }
}

enum StickerConverter {
    struct Output {
        let data: Data
        let ext: String
    }

    static func convert(path: String, format: StickerFormat) async throws -> Output {
        try Task.checkCancellation()
        let url = URL(fileURLWithPath: path)
        switch format {
        case .stickerFormatWebp:
            guard let image = StickerPreview.image(at: url, side: 512, animate: false)?.cgImage
            else { throw ConversionError.decode }
            return try png(image)
        case .stickerFormatTgs:
            let animation = try loadAnimation(at: url)
            let duration = min(animation.duration, 3)
            let count = max(2, Int((duration * min(20, animation.framerate)).rounded()))
            let frames = try await render(animation, count: count)
            return try gif(frames, duration: duration)
        case .stickerFormatWebm:
            guard let frames = WebmStickerDecoder.decodeFrames(atPath: path, maxFrames: 60, maxSide: 256),
                  let first = frames.first else { throw ConversionError.decode }
            if frames.count == 1 { return try png(first.image) }
            return try gif(frames.map(\.image), duration: first.duration * Double(frames.count))
        }
    }

    // Telegram 的封面也可能是 TGS 或 WebM。这里只解码预览，不生成要发送的 GIF。
    static func preview(at url: URL, format: StickerFormat, side: Int) async throws -> UIImage {
        try Task.checkCancellation()
        switch format {
        case .stickerFormatWebp:
            guard let image = StickerPreview.image(at: url, side: side, animate: false)
            else { throw ConversionError.decode }
            return image
        case .stickerFormatTgs:
            let animation = try loadAnimation(at: url)
            let duration = min(3, animation.duration)
            let count = max(1, min(18, Int((duration * 12).rounded())))
            let frames = try await render(animation, count: count, side: CGFloat(side))
            let images = frames.map { UIImage(cgImage: $0) }
            guard let result = UIImage.animatedImage(with: images, duration: duration)
            else { throw ConversionError.decode }
            return result
        case .stickerFormatWebm:
            guard let frames = WebmStickerDecoder.decodeFrames(atPath: url.path, maxFrames: 18, maxSide: side),
                  let first = frames.first else { throw ConversionError.decode }
            if frames.count == 1 { return UIImage(cgImage: first.image) }
            let images = frames.map { UIImage(cgImage: $0.image) }
            let duration = first.duration * Double(frames.count)
            guard let result = UIImage.animatedImage(with: images, duration: duration)
            else { throw ConversionError.decode }
            return result
        }
    }

    private static func loadAnimation(at url: URL) throws -> LottieAnimation {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 1024 * 1024 else { throw ConversionError.decode }
        let animation = try LottieAnimation.from(data: unzip(data))
        guard animation.duration.isFinite, animation.duration > 0,
              animation.framerate.isFinite, animation.framerate > 0,
              animation.size.width > 0, animation.size.height > 0 else { throw ConversionError.decode }
        return animation
    }

    private static func fitted(_ size: CGSize, limit: CGFloat = 256) -> CGSize {
        let scale = min(1, limit / max(1, size.width, size.height))
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    @MainActor
    private static func render(_ animation: LottieAnimation, count: Int, side: CGFloat = 256) async throws -> [CGImage] {
        let config = LottieConfiguration(renderingEngine: .mainThread)
        let view = LottieAnimationView(animation: animation, configuration: config)
        view.frame = CGRect(origin: .zero, size: fitted(animation.size, limit: side))
        view.contentMode = .scaleAspectFit
        view.backgroundBehavior = .stop
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: view.bounds.size, format: format)
        var frames: [CGImage] = []
        for i in 0..<count {
            try Task.checkCancellation()
            let frame = autoreleasepool {
                view.currentProgress = CGFloat(i) / CGFloat(count)
                view.forceDisplayUpdate()
                return renderer.image { view.layer.render(in: $0.cgContext) }.cgImage
            }
            guard let frame else { throw ConversionError.decode }
            frames.append(frame)
            await Task.yield()
        }
        return frames
    }

    private static func png(_ image: CGImage) throws -> Output {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw ConversionError.encode }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.encode }
        return Output(data: bytes as Data, ext: "png")
    }

    private static func gif(_ frames: [CGImage], duration: Double) throws -> Output {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            bytes, UTType.gif.identifier as CFString, frames.count, nil) else { throw ConversionError.encode }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
        let delay = duration / Double(frames.count)
        let options = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
        for frame in frames {
            try Task.checkCancellation()
            autoreleasepool { CGImageDestinationAddImage(destination, frame, options) }
        }
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.encode }
        return Output(data: bytes as Data, ext: "gif")
    }

    private static func unzip(_ data: Data) throws -> Data {
        guard data.count > 18, data[0] == 0x1f, data[1] == 0x8b, data[2] == 8 else {
            throw ConversionError.decode
        }
        let flags = data[3]
        var offset = 10
        if flags & 4 != 0 { offset += 2 + Int(data[10]) + Int(data[11]) * 256 }
        for bit: UInt8 in [8, 16] where flags & bit != 0 {
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 2 != 0 { offset += 2 }
        let size = Int(data.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard offset < data.count - 8, size > 0, size <= 16 * 1024 * 1024 else { throw ConversionError.decode }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                compression_decode_buffer(out.bindMemory(to: UInt8.self).baseAddress!, size,
                    input.bindMemory(to: UInt8.self).baseAddress! + offset, data.count - 8 - offset, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ConversionError.decode }
        return output
    }
}
