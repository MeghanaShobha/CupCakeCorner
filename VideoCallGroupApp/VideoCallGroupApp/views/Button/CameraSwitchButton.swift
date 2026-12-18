//
//  CameraSwitchButton.swift
//  VideoCallGroupApp
//
//  Created by Meghana IOS on 15/12/26.
//

import SwiftUI

struct CameraSwitchButton: View {
    let action: () -> Void

    var body: some View {
        CircleControlButton(systemImage: "arrow.triangle.2.circlepath.camera.fill", action: action)
    }
}
