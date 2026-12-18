//
//  AudioCallManager.swift
//  AudioCall_App
//
//  Created by Meghana IOS on 08/12/26.
//


import Foundation
import Combine
import AVFoundation
import WebRTC
import SocketIO

enum CallState: Equatable {
    case idle, calling, incoming, connecting, connected
}

final class AudioCallManager: NSObject, ObservableObject {

    @Published private(set) var state: CallState = .idle
    @Published private(set) var statusText = "Ready to call"
    @Published private(set) var remoteName = ""
    @Published private(set) var isMuted = false
    @Published private(set) var isSpeakerOn = false
    @Published private(set) var duration: TimeInterval = 0

    private let socketService: CallSocketService
    private static let factory = RTCPeerConnectionFactory()

    private var peerConnection: RTCPeerConnection?
    private var audioTrack: RTCAudioTrack?

    private var remoteUserId: String?
    private var pendingOffer: RTCSessionDescription?
    private var pendingIceCandidates: [RTCIceCandidate] = []
    private var timer: Timer?

    private var socket: SocketIOClient { socketService.socket }

    private var mediaConstraints: RTCMediaConstraints {
        RTCMediaConstraints(
            mandatoryConstraints: [
                "OfferToReceiveAudio": "true",
            ],
            optionalConstraints: nil
        )
    }

    init(socketService: CallSocketService) {
        self.socketService = socketService
        super.init()
        configureSocketListeners()
    }

    func startCall(to receiverId: String) {
        let id = receiverId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            statusText = "Enter receiver ID"
            return
        }
        guard state == .idle else { return }

        requestMicrophonePermission { [weak self] granted in
            guard let self else { return }
            guard granted else {
                self.statusText = "Microphone permission denied"
                return
            }

            self.remoteUserId = id
            self.remoteName = id
            self.state = .calling
            self.statusText = "Calling..."

            self.configureAudioSession()
            guard self.createPeerConnection() else {
                self.cleanup(status: "Unable to start call")
                return
            }

            self.peerConnection?.offer(for: self.mediaConstraints) { [weak self] offer, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard let offer, error == nil else {
                        print("Offer error:", error?.localizedDescription ?? "unknown")
                        self.cleanup(status: "Unable to create offer")
                        return
                    }
                    self.peerConnection?.setLocalDescription(offer) { [weak self] error in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            if let error {
                                print("Local description error:", error)
                                self.cleanup(status: "Call failed")
                                return
                            }
                            self.socket.emit("call:start", [
                                "to": id,
                                "offer": ["type": "offer", "sdp": offer.sdp]
                            ])
                            self.statusText = "Ringing..."
                        }
                    }
                }
            }
        }
    }

    func acceptCall() {
        guard state == .incoming, let offer = pendingOffer, let remoteId = remoteUserId else { return }

        requestMicrophonePermission { [weak self] granted in
            guard let self else { return }
            guard granted else {
                self.statusText = "Microphone permission denied"
                self.rejectCall()
                return
            }

            self.state = .connecting
            self.statusText = "Connecting..."
            self.configureAudioSession()
            guard self.createPeerConnection() else {
                self.cleanup(status: "Unable to accept call")
                return
            }

            self.peerConnection?.setRemoteDescription(offer) { [weak self] error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let error {
                        print("Remote offer error:", error)
                        self.cleanup(status: "Call failed")
                        return
                    }
                    self.flushPendingIceCandidates()

                    self.peerConnection?.answer(for: self.mediaConstraints) { [weak self] answer, error in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            guard let answer, error == nil else {
                                print("Answer error:", error?.localizedDescription ?? "unknown")
                                self.cleanup(status: "Call failed")
                                return
                            }
                            self.peerConnection?.setLocalDescription(answer) { [weak self] error in
                                DispatchQueue.main.async {
                                    guard let self else { return }
                                    if let error {
                                        print("Local answer error:", error)
                                        self.cleanup(status: "Call failed")
                                        return
                                    }
                                    self.socket.emit("call:answer", [
                                        "to": remoteId,
                                        "answer": ["type": "answer", "sdp": answer.sdp]
                                    ])
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func rejectCall() {
        if let remoteUserId {
            socket.emit("call:reject", ["to": remoteUserId])
        }
        cleanup(status: "Call rejected")
    }

    func endCall() {
        if let remoteUserId {
            socket.emit("call:end", ["to": remoteUserId])
        }
        cleanup(status: "Call ended")
    }

    func toggleMute() {
        isMuted.toggle()
        audioTrack?.isEnabled = !isMuted
    }

    func toggleSpeaker() {
        isSpeakerOn.toggle()
        applySpeakerRoute()
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
            try session.setActive(true)
            applySpeakerRoute()
        } catch {
            print("Audio session error:", error)
        }
    }

    private func applySpeakerRoute() {
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(isSpeakerOn ? .speaker : .none)
    }

    private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    @discardableResult
    private func createPeerConnection() -> Bool {
        let config = RTCConfiguration()
        config.iceServers = [
            RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"]),
            RTCIceServer(
                urlStrings: ["turn:YOUR_TURN_HOST:3478"],
                username: "YOUR_USERNAME",
                credential: "YOUR_PASSWORD"
            )
        ]
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )

        guard let pc = Self.factory.peerConnection(
            with: config,
            constraints: constraints,
            delegate: self
        ) else { return false }

        let source = Self.factory.audioSource(
            with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        )
        let track = Self.factory.audioTrack(with: source, trackId: "audio0")
        track.isEnabled = !isMuted
        pc.add(track, streamIds: ["audioStream"])

        peerConnection = pc
        audioTrack = track
        return true
    }

    private func flushPendingIceCandidates() {
        guard let pc = peerConnection, pc.remoteDescription != nil else { return }
        for candidate in pendingIceCandidates {
            pc.add(candidate) { error in
                if let error { print("Add ICE error:", error) }
            }
        }
        pendingIceCandidates.removeAll()
    }

    private func handleRemoteIceCandidate(_ candidate: RTCIceCandidate) {
        if let pc = peerConnection, pc.remoteDescription != nil {
            pc.add(candidate) { error in
                if let error { print("Add ICE error:", error) }
            }
        } else {
            pendingIceCandidates.append(candidate)
        }
    }

    private func cleanup(status: String) {
        stopTimer()
        peerConnection?.close()
        peerConnection = nil
        audioTrack = nil
        pendingOffer = nil
        pendingIceCandidates.removeAll()
        remoteUserId = nil
        remoteName = ""
        isMuted = false
        isSpeakerOn = false
        state = .idle
        statusText = status
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startTimer() {
        stopTimer()
        duration = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.duration += 1
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        duration = 0
    }

    private func configureSocketListeners() {

        socket.on("call:incoming") { [weak self] data, _ in
            guard let payload = data.first as? [String: Any],
                  let from = payload["from"] as? String,
                  let offerData = payload["offer"] as? [String: Any],
                  let sdp = offerData["sdp"] as? String else { return }
            let name = payload["name"] as? String ?? from

            DispatchQueue.main.async {
                guard let self else { return }
                guard self.state == .idle else {
                    self.socket.emit("call:reject", ["to": from]) 
                    return
                }
                self.remoteUserId = from
                self.remoteName = name
                self.pendingOffer = RTCSessionDescription(type: .offer, sdp: sdp)
                self.state = .incoming
                self.statusText = "Incoming call..."
            }
        }

        socket.on("call:answer") { [weak self] data, _ in
            guard let payload = data.first as? [String: Any],
                  let answerData = payload["answer"] as? [String: Any],
                  let sdp = answerData["sdp"] as? String else { return }

            DispatchQueue.main.async {
                guard let self, self.state == .calling else { return }
                let answer = RTCSessionDescription(type: .answer, sdp: sdp)
                self.state = .connecting
                self.statusText = "Connecting..."
                self.peerConnection?.setRemoteDescription(answer) { [weak self] error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        if let error {
                            print("Remote answer error:", error)
                            self.cleanup(status: "Call failed")
                            return
                        }
                        self.flushPendingIceCandidates()
                    }
                }
            }
        }

        socket.on("call:ice") { [weak self] data, _ in
            guard let payload = data.first as? [String: Any],
                  let candidateData = payload["candidate"] as? [String: Any],
                  let sdp = candidateData["sdp"] as? String,
                  let index = candidateData["sdpMLineIndex"] as? Int else { return }
            let mid = candidateData["sdpMid"] as? String

            DispatchQueue.main.async {
                guard let self, self.state != .idle else { return }
                let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32(index), sdpMid: mid)
                self.handleRemoteIceCandidate(candidate)
            }
        }

        socket.on("call:end") { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.state != .idle else { return }
                self.cleanup(status: "Call ended by other person")
            }
        }

        socket.on("call:reject") { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.state != .idle else { return }
                self.cleanup(status: "Call rejected")
            }
        }

        socket.on("call:unavailable") { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.state != .idle else { return }
                self.cleanup(status: "User is offline")
            }
        }
    }
}

extension AudioCallManager: RTCPeerConnectionDelegate {

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async {
            guard let remoteUserId = self.remoteUserId else { return }
            self.socket.emit("call:ice", [
                "to": remoteUserId,
                "candidate": [
                    "sdp": candidate.sdp,
                    "sdpMLineIndex": Int(candidate.sdpMLineIndex),
                    "sdpMid": candidate.sdpMid ?? ""
                ]
            ])
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async {
            guard self.state != .idle else { return }
            switch newState {
            case .connected, .completed:
                if self.state != .connected {
                    self.state = .connected
                    self.statusText = "Connected"
                    self.startTimer()
                }
            case .checking:
                self.statusText = "Connecting..."
            case .disconnected:
                self.statusText = "Reconnecting..."
            case .failed:
                self.cleanup(status: "Connection failed")
            default:
                break
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}


#if DEBUG
extension AudioCallManager {
    static func preview(
        state: CallState,
        name: String = "Meghana",
        status: String = "Connected",
        muted: Bool = false,
        speaker: Bool = false,
        duration: TimeInterval = 155
    ) -> AudioCallManager {
        let service = CallSocketService(serverURL: "https://friday-everyday-effective.ngrok-free.dev/", userId: "preview")!
        let manager = AudioCallManager(socketService: service)
        manager.state = state
        manager.remoteName = name
        manager.statusText = status
        manager.isMuted = muted
        manager.isSpeakerOn = speaker
        manager.duration = duration
        return manager
    }
}
#endif
