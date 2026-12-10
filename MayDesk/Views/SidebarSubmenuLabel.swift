//
//  SidebarSubmenuLabel.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 10/12/26.
//

import SwiftUI

/// Shared label for every sidebar submenu, so submenus stay visually lighter than their parent menu.
struct SidebarSubmenuLabel: View {
    let title: String

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(.secondary)
        }
    }
}
