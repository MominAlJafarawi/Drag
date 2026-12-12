import AppKit
import ImageIO
import UniformTypeIdentifiers
import CoreImage

/// Image reading and writing with ImageIO. WebP is written with cwebp (ImageIO cannot).
enum ImageKit {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// The image with its EXIF rotation applied.
    static func load(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            throw DragError("ما قدرت أقرأ الصورة \(url.lastPathComponent)", "Cannot read image \(url.lastPathComponent)")
        }
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            throw DragError("ما قدرت أفتح الصورة \(url.lastPathComponent)", "Cannot decode \(url.lastPathComponent)")
        }
        return img
    }

    /// Original metadata without orientation (the pixels are already upright).
    static func metadata(_ url: URL) -> [CFString: Any] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              var p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return [:] }
        p[kCGImagePropertyOrientation] = 1
        if var tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            p[kCGImagePropertyTIFFDictionary] = tiff
        }
        for k in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight] { p.removeValue(forKey: k) }
        return p
    }

    static func hasAlpha(_ img: CGImage) -> Bool {
        switch img.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// Paints transparent parts white (JPEG has no transparency).
    static func flatten(_ img: CGImage, color: CGColor = .white) -> CGImage {
        guard hasAlpha(img) else { return img }
        return draw(width: img.width, height: img.height) { ctx in
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        }
    }

    static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        body(ctx)
        return ctx.makeImage()!
    }

    static func scaled(_ img: CGImage, width: Int, height: Int) -> CGImage {
        draw(width: max(1, width), height: max(1, height)) { ctx in
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Format by file extension.
    static func type(for ext: String) -> UTType {
        switch ext.lowercased() {
        case "jpg", "jpeg": return .jpeg
        case "png": return .png
        case "heic": return .heic
        case "avif": return UTType("public.avif") ?? .heic
        case "tiff", "tif": return .tiff
        case "gif": return .gif
        case "bmp": return .bmp
        default: return UTType(filenameExtension: ext) ?? .png
        }
    }

    /// Encodes to bytes. quality 0...1 (ignored for PNG).
    static func encode(_ img: CGImage, ext: String, quality: Double, metadata: [CFString: Any] = [:]) throws -> Data {
        let e = ext.lowercased()
        if e == "webp" { return try encodeWebP(img, quality: quality) }
        let type = type(for: e)
        let image = (type == .jpeg || type == .bmp) ? flatten(img) : img
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw DragError("الصيغة \(ext) مش مدعومة", "Format \(ext) is not supported")
        }
        var props = metadata
        props[kCGImageDestinationLossyCompressionQuality] = quality
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw DragError("فشل حفظ الصورة", "Saving the image failed") }
        return data as Data
    }

    static func encodeWebP(_ img: CGImage, quality: Double, targetBytes: Int? = nil) throws -> Data {
        let png = Temp.file("png"), out = Temp.file("webp")
        defer { try? FileManager.default.removeItem(at: png); try? FileManager.default.removeItem(at: out) }
        try encode(img, ext: "png", quality: 1).write(to: png)
        var args = ["-quiet", "-mt", "-q", String(Int(quality * 100))]
        if let targetBytes { args += ["-size", String(targetBytes), "-pass", "6"] }
        try Shell.run("cwebp", args + [png.path, "-o", out.path])
        return try Data(contentsOf: out)
    }

    static func write(_ img: CGImage, to url: URL, quality: Double = 0.9, metadata: [CFString: Any] = [:]) throws {
        try encode(img, ext: url.pathExtension, quality: quality, metadata: metadata).write(to: url, options: .atomic)
    }

    /// Loads any image as CGImage, including WebP (via ImageIO, which can read it).
    static func ciImage(_ img: CGImage) -> CIImage { CIImage(cgImage: img) }

    static func cgImage(_ ci: CIImage, rect: CGRect? = nil) -> CGImage? {
        ciContext.createCGImage(ci, from: rect ?? ci.extent, format: .RGBA8,
                                colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
