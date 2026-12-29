//
//  PurchasePixelSky.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/28.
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

import CoreFoundation
import CoreGraphics
import SwiftUI
import UIKit

struct PurchasePixelSky: View {
    var body: some View {
        Image(uiImage: Self.image)
            .resizable()
            .interpolation(.none)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    // Paint once at the artwork's native resolution, independent of the screen scale.
    private static let image: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 205, height: 123), format: format)
        return renderer.image { draw(in: $0.cgContext) }
    }()

    private static func draw(in context: CGContext) {
        context.setShouldAntialias(false)
        let space = CGColorSpace(name: CGColorSpace.sRGB)
        func color(_ rgba: UInt32) -> CGColor {
            CGColor(srgbRed: CGFloat(rgba >> 24) / 255,
                    green: CGFloat((rgba >> 16) & 255) / 255,
                    blue: CGFloat((rgba >> 8) & 255) / 255,
                    alpha: CGFloat(rgba & 255) / 255)
        }
        func gradient(_ colors: [UInt32], _ stops: [CGFloat]) -> CGGradient? {
            CGGradient(colorsSpace: space, colors: colors.map(color) as CFArray, locations: stops)
        }
        func vertical(_ y: CGFloat, _ end: CGFloat, _ colors: [UInt32]) {
            let stops = colors.indices.map { CGFloat($0) / CGFloat(colors.count - 1) }
            guard let ramp = gradient(colors, stops) else { return }
            context.drawLinearGradient(ramp, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: end), options: [])
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            context.fill(CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded()))
        }

        // A fixed seed keeps the stars, ridgelines and reflections in the same positions.
        var seed = 72
        func random() -> CGFloat {
            seed = (seed * 16_807) % 2_147_483_647
            return CGFloat(seed) / 2_147_483_647
        }

        vertical(0, 69, [0x0b1131ff, 0x18285aff, 0x40469eff, 0x9164beff, 0xff967dff])
        let center = CGPoint(x: 159, y: 52)
        if let halo = gradient([0xffac65c7, 0xff728941, 0xff507000], [0, 0.52, 1]) {
            context.drawRadialGradient(halo, startCenter: center, startRadius: 4,
                                       endCenter: center, endRadius: 52, options: .drawsBeforeStartLocation)
        }
        let starPalette: [UInt32] = [0x85e7ff88, 0xffffff42, 0xfff185aa, 0xfeffff8f]
        let stars = starPalette.map(color)
        for i in 0..<90 {
            context.setFillColor(stars[i % stars.count])
            rect(random() * 205, random() * 49, 1, 1)
        }
        let flares: [(CGFloat, CGFloat)] = [(44,15), (118,22), (130,38), (189,35), (77,28), (150,11), (27,44)]
        for (x, y) in flares {
            context.setFillColor(color(0xb4f2ff9c))
            rect(x, y - 2, 1, 5)
            context.setFillColor(color(0xdceaffdb))
            rect(x - 1, y, 3, 1)
            context.setFillColor(color(0xfffff7ff))
            rect(x, y, 1, 1)
        }

        // Leave three scan lines open across the setting sun.
        if let sun = gradient([0xfffbc2ff, 0xffd17dff, 0xff827aff], [0, 0.52, 1]) {
            context.saveGState()
            for y in -15...15 where y != 6 && y != 10 && y != 13 {
                let radius = CGFloat(240 - y * y).squareRoot().rounded()
                context.addRect(CGRect(x: center.x - radius, y: center.y + CGFloat(y),
                                       width: radius * 2 + 1, height: 1))
            }
            context.clip()
            context.drawLinearGradient(sun, start: CGPoint(x: 0, y: 36), end: CGPoint(x: 0, y: 69), options: [])
            context.restoreGState()
        }
        let clouds: [(CGFloat, CGFloat, CGFloat)] = [
            (94,38,23), (122,49,22), (171,46,37), (103,53,32), (179,37,28), (54,44,27)
        ]
        for (x, y, width) in clouds {
            context.setFillColor(color(0xffb69d84))
            rect(x, y, width, 1)
            context.setFillColor(color(0xfdadab6a))
            rect(x + 5, y - 1, width - 11, 1)
            context.setFillColor(color(0xfa9bac68))
            rect(x + 8, y - 2, width - 18, 1)
            context.setFillColor(color(0xffbe9f7d))
            rect(x - 7, y + 2, width * 0.36, 1)
        }

        func ridge(_ points: [(Int, Int)], _ rgba: UInt32, base: CGFloat, jitter: CGFloat) {
            context.setFillColor(color(rgba))
            for ((x1, y1), (x2, y2)) in zip(points, points.dropFirst()) {
                for x in x1..<x2 {
                    let slope = CGFloat((y2 - y1) * (x - x1)) / CGFloat(x2 - x1)
                    let y = (CGFloat(y1) + slope + random() * jitter).rounded()
                    rect(CGFloat(x), y, 1, base - y)
                }
            }
        }
        ridge([(0,48), (56,37), (100,50), (110,45), (134,59), (141,56), (151,64), (163,68),
               (182,49), (185,52), (205,37)], 0x7654a4ff, base: 70, jitter: 1.7)
        ridge([(0,39), (85,58), (103,50), (127,62), (137,60), (156,69), (168,67), (178,60),
               (183,61), (205,44)], 0x473e89ff, base: 70, jitter: 1.4)

        // Lake and reflected sunlight.
        vertical(69, 123, [0xb476bbff, 0x544a9bff, 0x202e60ff, 0x111832ff, 0x0b0e1dff])
        let ripple = color(0x15185d33)
        for _ in 0..<200 {
            let y = random() * 26
            context.setFillColor(ripple)
            rect(100 + random() * 105, 69 + y, 2 + random() * 8, 1)
            context.setFillColor(red: 1, green: 191 / 255, blue: 133 / 255, alpha: 0.84 - y / 32)
            rect(157 + (random() - 0.5) * (18 + y * 0.4), 69 + y, 1 + random() * 6, 1)
        }

        // Trees share the fill of the ridge beneath them.
        func pine(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat) {
            rect(x, y - height, 1, height)
            for n in 1..<(Int(height.rounded(.up)) - 1) {
                let radius = (CGFloat(n) * 0.21 * (n.isMultiple(of: 4) ? 0.64 : 1)).rounded(.down)
                rect(x - radius, y - height + CGFloat(n), radius * 2 + 1, 1)
            }
        }
        ridge([(0,41), (39,46), (83,54), (103,59), (111,57), (139,70), (148,72)],
              0x292760ff, base: 76, jitter: 1)
        ridge([(168,75), (184,66), (192,58), (205,53)], 0x272359ff, base: 77, jitter: 2)
        for x in stride(from: 183, to: 205, by: 2) {
            pine(CGFloat(x), 71 - CGFloat(x - 183) * 0.55, 6 + random() * 11)
        }
        ridge([(0,45), (73,72), (110,65), (128,75), (143,81), (155,95), (170,101), (185,84),
               (196,76), (205,75)], 0x0c1029ff, base: 116, jitter: 1.5)
        for x in stride(from: 84, through: 141, by: 3) {
            pine(CGFloat(x), 68 + CGFloat(max(0, x - 104)) * 0.36, 3 + random() * 8)
        }
        for x in stride(from: 177, to: 205, by: 3) {
            pine(CGFloat(x), 93 - CGFloat(x - 177) * 0.69, 8 + random() * 16)
        }

        // Keep the title legible and blend into the solid hero background.
        if let fade = gradient([0x091027e8, 0x0d1330d9, 0x0b11321c, 0x0c133100], [0, 0.49, 0.84, 1]) {
            context.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 162, y: 0), options: [])
        }
        vertical(72, 123, [0x0b0e1d00, 0x0b0e1d91, 0x0b0e1dff])
    }
}
