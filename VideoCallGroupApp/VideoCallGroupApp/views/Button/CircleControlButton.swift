//
//  CircleControlButton.swift
//  VideoCallGroupApp
//
//  Created by Meghana IOS on 15/12/26.
//

import SwiftUI

struct CircleControlButton: View {
    let systemImage: String
    var background: Color = Color.white.opacity(0.2)
    var foreground: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(foreground)
                .frame(width: 52, height: 52)
                .background(background, in: Circle())
        }
    }
}
