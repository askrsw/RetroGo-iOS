//
//  RetroRomFolderIconRenderer.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/12.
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

import os
import UIKit

@MainActor
enum RetroRomFolderIconRenderer {
    private static let renderPointSize: CGFloat = 120
    private static let renderScale: CGFloat = 3

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    static func image(symbolName: String?, size: CGSize = CGSize(width: 120, height: 120), traits: UITraitCollection? = nil) -> UIImage? {
        guard let symbolName, !symbolName.isEmpty else {
            return UIImage(systemName: "folder.fill")
        }

        let cacheKey = symbolName as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let fileURL = cacheFileURL(for: symbolName)
        if FileManager.default.fileExists(atPath: fileURL.path),
           let diskImage = UIImage(contentsOfFile: fileURL.path),
           let cgImage = diskImage.cgImage {
            let template = UIImage(cgImage: cgImage, scale: renderScale, orientation: .up)
                .withRenderingMode(.alwaysTemplate)
            let cost = cgImage.bytesPerRow * cgImage.height
            cache.setObject(template, forKey: cacheKey, cost: cost)
            return template
        }

        guard let rendered = renderTemplateImage(symbolName: symbolName) else {
            return UIImage(systemName: "folder.fill")
        }

        if let pngData = rendered.pngData() {
            do {
                try pngData.write(to: fileURL, options: .atomic)
            } catch {
                RetroGoLogger.library.error("Failed to write folder icon cache for \(symbolName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        let cost: Int
        if let cgImage = rendered.cgImage {
            cost = cgImage.bytesPerRow * cgImage.height
        } else {
            cost = Int(renderPointSize * renderPointSize * renderScale * renderScale * 4)
        }
        cache.setObject(rendered, forKey: cacheKey, cost: cost)
        return rendered
    }

    private static func renderTemplateImage(symbolName: String) -> UIImage? {
        let config = UIImage.SymbolConfiguration(pointSize: renderPointSize, weight: .regular)
        guard let folder = UIImage(systemName: "folder.fill", withConfiguration: config),
              let symbol = UIImage(systemName: symbolName, withConfiguration: config) else {
            return nil
        }

        // Render only the alpha mask at a fixed high resolution. The image view supplies the folder tint.
        let factor = min(renderPointSize / folder.size.width, renderPointSize / folder.size.height)
        let canvas = CGSize(width: folder.size.width * factor, height: folder.size.height * factor)
        let fit = min(canvas.width * 0.46 / symbol.size.width, canvas.height * 0.42 / symbol.size.height)
        let width = symbol.size.width * fit
        let height = symbol.size.height * fit
        // Center in the body below the tab.
        let cutout = CGRect(x: (canvas.width - width) / 2, y: canvas.height * 0.57 - height / 2,
                            width: width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = renderScale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            folder.draw(in: CGRect(origin: .zero, size: canvas))
            symbol.draw(in: cutout, blendMode: .destinationOut, alpha: 1)
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    private static func cacheFileURL(for symbolName: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let encoded = symbolName.addingPercentEncoding(withAllowedCharacters: allowed) ?? symbolName
        let safe = encoded.replacingOccurrences(of: "..", with: "_")
        let folderPath = AppConfig.shared.sharedFolderIconCacheFolderPath
        return URL(fileURLWithPath: folderPath, isDirectory: true)
            .appendingPathComponent("folder_\(safe).png")
    }
}
