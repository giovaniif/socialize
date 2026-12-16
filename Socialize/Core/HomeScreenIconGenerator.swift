import UIKit
import Photos

/// Generates crisp 1024x1024 Home Screen app icons for Instagram and X
/// and saves them to the user's Photo Library in one tap for iOS Shortcuts.
enum HomeScreenIconGenerator {
    enum SaveError: LocalizedError {
        case permissionDenied
        case saveFailed

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "Allow Photos access in Settings to save app icons."
            case .saveFailed:
                return "Couldn't save icon to Photos."
            }
        }
    }

    static func renderIcon(for platform: SocialPlatformID, size: CGFloat = 1024) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)

        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: CGSize(width: size, height: size))
            let cg = ctx.cgContext

            switch platform {
            case .instagram:
                drawInstagramIcon(in: cg, rect: rect)
            case .x:
                drawXIcon(in: cg, rect: rect)
            }
        }
    }

    static func saveToPhotos(platform: SocialPlatformID) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.permissionDenied
        }

        let image = renderIcon(for: platform, size: 1024)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: SaveError.saveFailed)
                }
            }
        }
    }

    // MARK: - Vector Drawing

    private static func drawInstagramIcon(in cg: CGContext, rect: CGRect) {
        let size = rect.width

        // Classic warm Instagram diagonal + radial gradient backdrop
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors = [
            UIColor(red: 0.99, green: 0.78, blue: 0.27, alpha: 1).cgColor, // warm yellow
            UIColor(red: 0.96, green: 0.38, blue: 0.22, alpha: 1).cgColor, // orange-red
            UIColor(red: 0.84, green: 0.16, blue: 0.46, alpha: 1).cgColor, // magenta
            UIColor(red: 0.51, green: 0.23, blue: 0.71, alpha: 1).cgColor, // purple
            UIColor(red: 0.32, green: 0.36, blue: 0.84, alpha: 1).cgColor, // royal blue
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.28, 0.55, 0.80, 1.0]

        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: size * 0.12, y: size * 0.92),
                end: CGPoint(x: size * 0.88, y: size * 0.08),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // White rounded camera outline
        let stroke = size * 0.068
        let inset = size * 0.185
        let outerRect = rect.insetBy(dx: inset, dy: inset)
        let cornerRadius = outerRect.width * 0.28

        cg.setStrokeColor(UIColor.white.cgColor)
        cg.setLineWidth(stroke)
        let outerPath = UIBezierPath(roundedRect: outerRect, cornerRadius: cornerRadius)
        cg.addPath(outerPath.cgPath)
        cg.strokePath()

        // Inner lens circle
        let lensRadius = outerRect.width * 0.24
        let lensRect = CGRect(
            x: rect.midX - lensRadius,
            y: rect.midY - lensRadius,
            width: lensRadius * 2,
            height: lensRadius * 2
        )
        cg.strokeEllipse(in: lensRect)

        // Top-right flash dot
        let dotRadius = outerRect.width * 0.062
        let dotCenter = CGPoint(
            x: outerRect.maxX - outerRect.width * 0.21,
            y: outerRect.minY + outerRect.height * 0.21
        )
        let dotRect = CGRect(
            x: dotCenter.x - dotRadius,
            y: dotCenter.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        )
        cg.setFillColor(UIColor.white.cgColor)
        cg.fillEllipse(in: dotRect)
    }

    private static func drawXIcon(in cg: CGContext, rect: CGRect) {
        let s = rect.width

        // Pure deep black backdrop
        cg.setFillColor(UIColor.black.cgColor)
        cg.fill(rect)

        // Crisp geometric X mark (hollow double-stroke main diagonal + solid counter-diagonal)
        cg.setFillColor(UIColor.white.cgColor)

        // Counter diagonal (top-right to bottom-left)
        let slash = UIBezierPath()
        slash.move(to: CGPoint(x: s * 0.725, y: s * 0.205))
        slash.addLine(to: CGPoint(x: s * 0.805, y: s * 0.205))
        slash.addLine(to: CGPoint(x: s * 0.275, y: s * 0.795))
        slash.addLine(to: CGPoint(x: s * 0.195, y: s * 0.795))
        slash.close()
        cg.addPath(slash.cgPath)
        cg.fillPath()

        // Main hollow diagonal (top-left to bottom-right)
        let mainOuter = UIBezierPath()
        mainOuter.move(to: CGPoint(x: s * 0.195, y: s * 0.205))
        mainOuter.addLine(to: CGPoint(x: s * 0.420, y: s * 0.205))
        mainOuter.addLine(to: CGPoint(x: s * 0.805, y: s * 0.795))
        mainOuter.addLine(to: CGPoint(x: s * 0.580, y: s * 0.795))
        mainOuter.close()
        cg.addPath(mainOuter.cgPath)
        cg.fillPath()

        // Inner cutout to create the signature X ribbon look
        cg.setFillColor(UIColor.black.cgColor)
        let mainInner = UIBezierPath()
        mainInner.move(to: CGPoint(x: s * 0.295, y: s * 0.258))
        mainInner.addLine(to: CGPoint(x: s * 0.378, y: s * 0.258))
        mainInner.addLine(to: CGPoint(x: s * 0.705, y: s * 0.742))
        mainInner.addLine(to: CGPoint(x: s * 0.622, y: s * 0.742))
        mainInner.close()
        cg.addPath(mainInner.cgPath)
        cg.fillPath()
    }
}
