//
//  FeatureScreenshotCapture.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/4.
//  Copyright © 2026 haharsw. All rights reserved.
//
//  ---------------------------------------------------------------------------------
//  This file is part of RetroGo.
//  ---------------------------------------------------------------------------------
//
//  RetroGo is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  RetroGo is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <https://www.gnu.org/licenses/>.
//

#if DEBUG
import UIKit
import ObjcHelper
import os

/// Utility for capturing screenshots of a `UIView` (full or cropped region) and saving them
/// into `AppConfig.shared.featureScreenshotFolder` as PNG files for Feature Guide assets.
final class FeatureScreenshotCapture {
    static let shared = FeatureScreenshotCapture()

    private init() { }

    /// Captures the entire `view` or a sub-region (`frame` in `view`'s own coordinate space).
    /// Uses `drawHierarchy(in:afterScreenUpdates:)` first so SpriteKit (`SKView`), SwiftUI,
    /// and blur effects render faithfully, falling back to `layer.render(in:)` when off-screen.
    func capture(
        view: UIView,
        frame: CGRect? = nil,
        cornerRadius: CGFloat = 0,
        scale: CGFloat = DeviceConfig.screenScale,
        opaque: Bool = false,
        afterScreenUpdates: Bool = true
    ) -> UIImage? {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            RetroGoLogger.general.error("Cannot capture view with empty bounds")
            return nil
        }

        let targetRect: CGRect
        if let frame {
            let clipped = frame.intersection(bounds)
            guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else {
                RetroGoLogger.general.error("Capture frame does not intersect view bounds")
                return nil
            }
            targetRect = clipped
        } else {
            targetRect = bounds
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale > 0 ? scale : DeviceConfig.screenScale
        format.opaque = cornerRadius > 0 ? false : opaque

        let renderer = UIGraphicsImageRenderer(size: targetRect.size, format: format)
        return renderer.image { context in
            let cgContext = context.cgContext
            if cornerRadius > 0 {
                UIBezierPath(
                    roundedRect: CGRect(origin: .zero, size: targetRect.size),
                    cornerRadius: cornerRadius
                ).addClip()
            }
            cgContext.translateBy(x: -targetRect.origin.x, y: -targetRect.origin.y)
            let drawn = view.drawHierarchy(in: bounds, afterScreenUpdates: afterScreenUpdates)
            if !drawn {
                view.layer.render(in: cgContext)
            }
        }
    }

    /// Captures a `UIView` (or a cropped `frame` inside it) and writes the resulting PNG
    /// to `AppConfig.shared.featureScreenshotFolder`.
    @discardableResult
    func saveScreenshot(
        of view: UIView,
        frame: CGRect? = nil,
        cornerRadius: CGFloat = 0,
        name: String,
        appendLanguageSuffix: Bool = false,
        scale: CGFloat = DeviceConfig.screenScale,
        opaque: Bool = false,
        afterScreenUpdates: Bool = true
    ) -> URL? {
        guard let image = capture(
            view: view,
            frame: frame,
            cornerRadius: cornerRadius,
            scale: scale,
            opaque: opaque,
            afterScreenUpdates: afterScreenUpdates
        ) else {
            return nil
        }
        return save(image: image, name: name, appendLanguageSuffix: appendLanguageSuffix)
    }

    /// Saves a `UIImage` as PNG into `AppConfig.shared.featureScreenshotFolder`.
    @discardableResult
    func save(
        image: UIImage,
        name: String,
        appendLanguageSuffix: Bool = false
    ) -> URL? {
        guard let data = image.pngData() else {
            RetroGoLogger.general.error("Failed to encode feature screenshot as PNG: \(name, privacy: .public)")
            return nil
        }

        let fileName = resolvedFileName(name: name, appendLanguageSuffix: appendLanguageSuffix)
        let folderURL = URL(fileURLWithPath: AppConfig.shared.featureScreenshotFolder, isDirectory: true)
        let fileURL = folderURL.appendingPathComponent(fileName)

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            let pixelWidth = Int(image.size.width * image.scale)
            let pixelHeight = Int(image.size.height * image.scale)
            RetroGoLogger.general.info(
                "Saved feature screenshot \(fileName, privacy: .public) (\(pixelWidth, privacy: .public)x\(pixelHeight, privacy: .public))"
            )
            return fileURL
        } catch {
            RetroGoLogger.general.error(
                "Failed to save feature screenshot \(fileName, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }

    private func resolvedFileName(name: String, appendLanguageSuffix: Bool) -> String {
        let trimmed = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
        let baseName: String
        if trimmed.lowercased().hasSuffix(".png") {
            baseName = String(trimmed.dropLast(4))
        } else {
            baseName = trimmed.isEmpty ? "feature_screenshot" : trimmed
        }

        if appendLanguageSuffix {
            let lang = Bundle.currentSimpleLanguageKey()
            return "\(baseName)_\(lang).png"
        }
        return "\(baseName).png"
    }
}
#endif
