//
//  EndCallButton.swift
//  VideoCallGroupApp
//
//  Created by Meghana IOS on 15/12/26.
//

import SwiftUI

struct EndCallButton: View {
    let action: () -> Void

    var body: some View {
        CircleControlButton(systemImage: "phone.down.fill", background: .red, action: action)
    }
}
