//
//  IncomingCallView.swift
//  VideoCall_App
//
//  Created by Meghana IOS on 14/12/26.
//

import SwiftUI

struct IncomingCallView: View {
    @ObservedObject var manager: VideoCallManager

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.09, blue: 0.16),
                    Color(red: 0.12, green: 0.18, blue: 0.30)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 30) {
                Text("Video Call")
                    .font(.title3)
                    .foregroundStyle(.white)
                Spacer()

                Circle()
                    .fill(Color.blue.opacity(0.4))
                    .frame(width: 130, height: 130)
                    .overlay {
                        Text(String(manager.peerId.prefix(1)).uppercased())
                            .font(.system(size: 55))
                            .foregroundStyle(.white)
                    }
                Text(manager.peerId)
                    .font(.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)

                Text(manager.statusText)
                    .foregroundStyle(.gray)

                Spacer()

                HStack(spacing: 70) {
                    
                    callButton(icon: "phone.down.fill", color: .red,
                               label: manager.state == .incoming ? "Reject" : "End Call") {
                        manager.endCall()
                    }
                    callButton(icon: "video.fill", color: .green, label: "Pick Up") {
                        manager.acceptCall()
                    }
                    .disabled(manager.state != .incoming)
                    .opacity(manager.state == .incoming ? 1 : 0.4)
                }
                .padding(.bottom, 40)
            }
            .padding()
        }
    }

    private func callButton(
        icon: String,
        color: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 65, height: 65)
                    .background(color)
                    .clipShape(Circle())
                Text(label)
                    .foregroundStyle(.white)
            }
        }
    }
}

extension VideoCallManager {
    static func preview(state: CallState, status: String) -> VideoCallManager {
        let service = CallSocketService(serverURL: "http://localhost:3000", userId: "preview")!
        let manager = VideoCallManager(socketService: service)
        manager.peerId = "Meghana"
        manager.state = state
        manager.statusText = status
        return manager
    }
}

#Preview {
    IncomingCallView(manager: .preview(state: .incoming, status: "Incoming video call"))
}
