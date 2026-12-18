//
//  MicrophoneButton.swift
//  VideoCallGroupApp
//
//  Created by Meghana IOS on 15/12/26.
//

import SwiftUI

struct MicrophoneButton: View {
    let isMuted: Bool
    let action: () -> Void

    var body: some View {
        CircleControlButton(systemImage: isMuted ? "mic.slash.fill" : "mic.fill",
                            background: isMuted ? .white : Color.white.opacity(0.2),
                            foreground: isMuted ? .black : .white,
                            action: action)
    }
}
