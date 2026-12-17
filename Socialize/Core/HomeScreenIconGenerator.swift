import UIKit
import Photos

/// Generates Socialize Home Screen icons for its two website shortcuts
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

            // Keep shortcuts visually distinct from the websites’ own apps.
            let colors = [UIColor(red: 0.27, green: 0.30, blue: 0.94, alpha: 1).cgColor,
                          UIColor(red: 0.60, green: 0.29, blue: 0.91, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size, y: size), options: [])
            }
            let symbol = platform == .instagram ? "photo.on.rectangle.angled" : "text.bubble.fill"
            let config = UIImage.SymbolConfiguration(pointSize: size * 0.48, weight: .medium)
            if let image = UIImage(systemName: symbol, withConfiguration: config) {
                let icon = image.withTintColor(.white, renderingMode: .alwaysOriginal)
                icon.draw(at: CGPoint(x: rect.midX - icon.size.width / 2, y: rect.midY - icon.size.height / 2))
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
}
