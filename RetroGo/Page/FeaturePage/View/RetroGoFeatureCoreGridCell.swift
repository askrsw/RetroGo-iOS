//
//  RetroGoFeatureCoreGridCell.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/3.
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

import SwiftUI
import RACoordinator

struct RetroGoFeatureCoreGridCell: View {
    static let iconSide: CGFloat = 60
    static let iconTitleSpacing: CGFloat = 6
    let core: EmuCoreInfoItem

    private var icon: UIImage {
        let size = CGSize(width: Self.iconSide, height: Self.iconSide)
        if let key = core.coreIcon {
            return IconRender.shared.platformIcon(key: key, size: size)
        }
        return IconRender.shared.settingsIcon(symbol: "cpu", background: .systemGray, size: size)
    }

    var body: some View {
        VStack(spacing: Self.iconTitleSpacing) {
            Image(uiImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: Self.iconSide, height: Self.iconSide)
                .accessibilityHidden(true)
            Text(verbatim: core.coreName)
                .font(.caption)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }
}
