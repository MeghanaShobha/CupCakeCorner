//
//  SpeakerButton.swift
//  VideoCallGroupApp
//
//  Created by Meghana IOS on 15/12/26.
//

import SwiftUI

struct SpeakerButton: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        CircleControlButton(systemImage: isOn ? "speaker.wave.2.fill" : "speaker.fill",
                            background: isOn ? Color.white.opacity(0.2) : .white,
                            foreground: isOn ? .white : .black,
                            action: action)
    }
}
