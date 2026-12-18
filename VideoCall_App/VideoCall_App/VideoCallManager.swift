//
//  VideoCallManager.swift
//  VideoCall_App
//
//  Created by Meghana IOS on 14/12/26.
//


import Foundation
import AVFoundation
import WebRTC
import Combine

enum CallState { case idle, calling, incoming, connecting, connected }

final class VideoCallManager: NSObject, ObservableObject {
    @Published var state: CallState = .idle
    @Published var statusText = "Ready"
    @Published var peerId = ""
    @Published var localTrack: RTCVideoTrack?
    @Published var remoteTrack: RTCVideoTrack?
    @Published var isMuted = false
    @Published var isCameraOff = false

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    private let socketService: CallSocketService
    private var pc: RTCPeerConnection?
    private var capturer: RTCCameraVideoCapturer?
    private var audioTrack: RTCAudioTrack?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var cameraPosition: AVCaptureDevice.Position = .front
    private let noConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)

    init(socketService: CallSocketService) {
        self.socketService = socketService
        super.init()
        socketService.onSignal = { [weak self] in self?.handle($0) }
    }

    func startCall(to user: String) {
        withPermissions {
            guard self.state == .idle else { return }
            self.peerId = user
            self.state = .calling
            self.statusText = "Calling \(user)..."
            self.send("call")
        }
    }

    func acceptCall() {
        withPermissions {
            guard self.state == .incoming else { return }
            self.state = .connecting
            self.statusText = "Connecting..."
            self.setupPeerConnection()
            self.send("accept")
        }
    }

    func endCall() {
        send(state == .incoming ? "reject" : "end")
        cleanUp("Call ended")
    }

    func toggleMute() {
        isMuted.toggle()
        audioTrack?.isEnabled = !isMuted
    }

    func toggleCamera() {
        isCameraOff.toggle()
        localTrack?.isEnabled = !isCameraOff
    }

    func switchCamera() {
        cameraPosition = cameraPosition == .front ? .back : .front
        startCapture()
    }

    private func withPermissions(_ action: @escaping () -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { camera in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                DispatchQueue.main.async {
                    if camera && mic { action() }
                    else { self.statusText = "Allow camera and microphone in Settings" }
                }
            }
        }
    }

    private func cleanUp(_ message: String) {
        capturer?.stopCapture()
        pc?.close()
        pc = nil; capturer = nil; audioTrack = nil
        localTrack = nil; remoteTrack = nil
        pendingCandidates = []
        isMuted = false; isCameraOff = false
        cameraPosition = .front
        state = .idle
        statusText = message
    }

    private func setupPeerConnection() {
        RTCAudioSessionConfiguration.webRTC().mode = AVAudioSession.Mode.videoChat.rawValue

        let config = RTCConfiguration()
        config.iceServers = [
            RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])
        ]
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        pc = Self.factory.peerConnection(with: config, constraints: noConstraints, delegate: self)

        let audio = Self.factory.audioTrack(with: Self.factory.audioSource(with: noConstraints), trackId: "audio0")
        let source = Self.factory.videoSource()
        let video = Self.factory.videoTrack(with: source, trackId: "video0")
        capturer = RTCCameraVideoCapturer(delegate: source)
        pc?.add(audio, streamIds: ["stream0"])
        pc?.add(video, streamIds: ["stream0"])
        audioTrack = audio
        localTrack = video
        startCapture()
    }

    private func startCapture() {
        guard let capturer,
              let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == cameraPosition })
        else { return }
        func width(_ f: AVCaptureDevice.Format) -> Int32 {
            CMVideoFormatDescriptionGetDimensions(f.formatDescription).width
        }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        guard let format = formats.min(by: { abs(width($0) - 1280) < abs(width($1) - 1280) }) else { return }
        let maxFps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        capturer.startCapture(with: device, format: format, fps: Int(min(maxFps, 30)))
    }

    private func send(_ type: String, _ extra: [String: Any] = [:]) {
        var message = extra
        message["type"] = type
        message["to"] = peerId
        socketService.send(message)
    }

    private func setLocalAndSend(_ sdp: RTCSessionDescription) {
        pc?.setLocalDescription(sdp) { [weak self] error in
            if let error {
                print("Set local description failed:", error)
                return
            }
            DispatchQueue.main.async {
                self?.send(RTCSessionDescription.string(for: sdp.type), ["sdp": sdp.sdp])
            }
        }
    }

    private func handle(_ message: [String: Any]) {
        guard let type = message["type"] as? String,
              let from = message["from"] as? String else { return }

        if type == "call" {
            if state == .idle {
                peerId = from
                state = .incoming
                statusText = "Incoming video call"
            } else {
                socketService.send(["type": "reject", "to": from])
            }
            return
        }
        guard from == peerId, state != .idle else { return }

        switch type {
        case "accept":
            guard state == .calling else { return }
            state = .connecting
            setupPeerConnection()
            pc?.offer(for: noConstraints) { [weak self] sdp, error in
                if let error { print("Offer failed:", error) }
                if let sdp { DispatchQueue.main.async { self?.setLocalAndSend(sdp) } }
            }
        case "reject": cleanUp("\(from) declined or is busy")
        case "unavailable": cleanUp("\(from) is offline")
        case "end": cleanUp("Call ended")
        case "offer", "answer":
            guard let sdp = message["sdp"] as? String, let current = pc else { return }
            let remote = RTCSessionDescription(type: RTCSessionDescription.type(for: type), sdp: sdp)
            current.setRemoteDescription(remote) { [weak self] error in
                DispatchQueue.main.async {
                    if let error { print("Set remote description failed:", error) }
                    guard let self, error == nil, current === self.pc else { return }
                    self.pendingCandidates.forEach(self.add)
                    self.pendingCandidates = []
                    if type == "offer" {
                        current.answer(for: self.noConstraints) { answer, error in
                            if let error { print("Answer failed:", error) }
                            if let answer { DispatchQueue.main.async { self.setLocalAndSend(answer) } }
                        }
                    }
                }
            }
        case "candidate":
            guard let sdp = message["candidate"] as? String,
                  let index = message["sdpMLineIndex"] as? Int else { return }
            let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32(index),
                                            sdpMid: message["sdpMid"] as? String)
            if pc?.remoteDescription == nil { pendingCandidates.append(candidate) }
            else { add(candidate) }
        default: break
        }
    }

    private func add(_ candidate: RTCIceCandidate) {
        pc?.add(candidate) { error in
            if let error { print("ICE error: \(error)") }
        }
    }
}

extension VideoCallManager: RTCPeerConnectionDelegate {
    func peerConnection(_ peer: RTCPeerConnection, didGenerate c: RTCIceCandidate) {
        DispatchQueue.main.async {
            guard peer === self.pc else { return }
            self.send("candidate", ["candidate": c.sdp, "sdpMLineIndex": Int(c.sdpMLineIndex),
                                    "sdpMid": c.sdpMid ?? ""])
        }
    }

    func peerConnection(_ peer: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        guard let track = receiver.track as? RTCVideoTrack else { return }
        DispatchQueue.main.async {
            if peer === self.pc { self.remoteTrack = track }
        }
    }

    func peerConnection(_ peer: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async {
            guard peer === self.pc else { return }
            if newState == .connected {
                self.state = .connected
                self.statusText = "Connected"
            }
            if newState == .disconnected { self.statusText = "Reconnecting..." }
            if newState == .failed {
                self.send("end")
                self.cleanUp("Connection failed. Try the same Wi-Fi")
            }
        }
    }

    func peerConnection(_ peer: RTCPeerConnection, didChange newState: RTCSignalingState) {}
    func peerConnection(_ peer: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peer: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peer: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnection(_ peer: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peer: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnectionShouldNegotiate(_ peer: RTCPeerConnection) {}
}
