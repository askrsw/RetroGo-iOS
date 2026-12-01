//
//  EmuCoreInfoItem+Extension.swift
//  RetroGo
//
//  Created by haharsw on 2026/5/22.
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

import RACoordinator

extension EmuCoreInfoItem {
    /// `systemID` comes from each core's core.info and is a compact libretro
    /// system key. cheat.sqlite uses gamerdb platform ids, so catalog browsing
    /// needs this explicit bridge. Some cores intentionally cover multiple
    /// databases (for example GB/GBC, or NES/FDS), so the result is plural.
    var cheatCatalogPlatformIds: [NSNumber] {
        switch coreId {
        case "mednafen-pce", "mednafen-supergrafx":
            return [25, 26, 27]
        case "mednafen-pce-fast":
            return [25, 26]
        default:
            break
        }
        switch systemID {
        case "dos":
            return [1]
        case "nes":
            return [9, 2]
        case "game_boy":
            return [3, 5]
        case "game_boy_advance":
            // GBA is the primary platform; list it first so the featured
            // catalog section and auto-binding prefer it over GB/GBC compat.
            return [4, 3, 5]
        case "super_nes":
            return [13, 3, 5]
        case "nintendo_64":
            return [7]
        case "nds":
            return [8]
        case "playstation":
            return [10]
        case "playstation_portable":
            return [11]
        case "mega_drive":
            return [17, 18]
        case "master_system":
            // SG-1000 (id 24) has no cht templates.
            return [16, 15]
        case "sega_saturn":
            return [12]
        case "dreamcast":
            // Only Dreamcast has cht templates; arcade sets stay out of the catalog.
            return [20]
        default:
            return []
        }
    }

    /// The packaged Beetle PCE exposes system RAM but its retro_cheat_set is a stub.
    var cheatCatalogMemoryOnly: Bool {
        coreId == "mednafen-pce"
    }

    var coreIcon: IconRender.PlatformIconKey? {
        switch coreId {
        case "dosbox-pure": return .dos
        case "fceumm": return .nes
        case "gambatte": return .gb
        case "gearboy": return .gbc
        case "mednafen-pce": return .pce
        case "mednafen-pce-fast": return .pceCD
        case "mednafen-pcfx": return .pcFX
        case "mednafen-psx": return .psx
        case "mednafen-saturn": return .beetleSaturn
        case "mednafen-supergrafx": return .superGrafx
        case "melondsds": return .ds
        case "mesen": return .mesen
        case "mesen-s": return .snes
        case "mgba": return .gba
        case "mupen64plus-next": return .n64
        case "nestopia": return .nestopia
        case "pcsx-rearmed": return .pcsxRearmed
        case "ppsspp": return .psp
        case "vbam": return .vbaM
        case "clownmdemu": return .md
        case "flycast": return .dreamcast
        case "gearsystem": return .sms
        case "yabause": return .yabause
        case "mame": return .mame
        default:
            return nil
        }
    }
}
