//
//  VideoCallView.swift
//  VideoCall_App
//
//  Created by Meghana IOS on 14/12/26.
//


import SwiftUI
import WebRTC

private struct CallButton: View {
    let icon: String
    var color: Color = .gray
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(color, in: Circle())
        }
    }
}

struct VideoCallView: View {
    @ObservedObject var manager: VideoCallManager

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RTCVideoView(track: manager.remoteTrack).ignoresSafeArea()

            VStack {
                HStack(alignment: .top) {
                    VStack(alignment: .leading) {
                        Text(manager.peerId).font(.headline)
                        Text(manager.statusText).font(.footnote)
                    }
                    .foregroundStyle(.white)
                    Spacer()
                    RTCVideoView(track: manager.localTrack)
                        .frame(width: 110, height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Spacer()
                HStack(spacing: 20) {
                    CallButton(icon: manager.isMuted ? "mic.slash.fill" : "mic.fill") { manager.toggleMute() }
                    CallButton(icon: manager.isCameraOff ? "video.slash.fill" : "video.fill") { manager.toggleCamera() }
                    CallButton(icon: "arrow.triangle.2.circlepath.camera") { manager.switchCamera() }
                    CallButton(icon: "phone.down.fill", color: .red) { manager.endCall() }
                }
            }
            .padding()
        }
    }
}

struct RTCVideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    
    final class Coordinator { var track: RTCVideoTrack? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView()
        view.videoContentMode = .scaleAspectFill
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        guard context.coordinator.track !== track else { return }
        context.coordinator.track?.remove(view)
        track?.add(view)
        context.coordinator.track = track
    }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
    }
}
