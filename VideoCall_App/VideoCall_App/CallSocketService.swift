//
//  CallSocketService.swift
//  VideoCall_App
//
//  Created by Meghana IOS on 14/12/26.
//

import Foundation
import SocketIO
import Combine

final class CallSocketService: ObservableObject {

    private let manager: SocketManager
    private let socket: SocketIOClient

    @Published private(set) var isConnected = false
    @Published private(set) var lastError: String?

    var onSignal: (([String: Any]) -> Void)?

    init?(serverURL: String, userId: String) {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else {
            print("Invalid server URL:", serverURL)
            return nil
        }
        print("Connecting to server:", trimmed)
        print("User ID:", userId)

        manager = SocketManager(
            socketURL: url,
            config: [
                .log(false),
                .compress,
                .forceWebsockets(true),
                .reconnects(true),
                .reconnectWait(2),
                .reconnectAttempts(-1),
                .extraHeaders(["ngrok-skip-browser-warning": "true"])
            ]
        )
        socket = manager.defaultSocket

        setupSocketListeners(userId: userId)
        connect()
    }

    deinit {
        print("Socket service deinitialized")
        socket.removeAllHandlers()
        socket.disconnect()
    }

    private func setupSocketListeners(userId: String) {
        socket.on(clientEvent: .connect) { [weak self] _, _ in
            self?.isConnected = true
            self?.lastError = nil
            self?.socket.emit("register", userId)
            print("Socket connected and registered:", userId)
        }

        socket.on(clientEvent: .disconnect) { [weak self] _, _ in
            self?.isConnected = false
            print("Socket disconnected!")
        }

        socket.on(clientEvent: .error) { [weak self] data, _ in
            self?.lastError = "Server error: \(data.first ?? "unknown")"
            print("Socket connection error:", data)
        }

        socket.on(clientEvent: .reconnectAttempt) { [weak self] _, _ in
            self?.isConnected = false
            print("Attempting to reconnect")
        }

        socket.on("signal") { [weak self] data, _ in
            guard let message = data.first as? [String: Any] else { return }
            print("Received signal:", message["type"] ?? "unknown")
            self?.onSignal?(message)
        }
    }

    func connect() {
        guard socket.status != .connected, socket.status != .connecting else { return }
        socket.connect()
        print("Socket connecting...")
    }

    func send(_ message: [String: Any]) {
        guard socket.status == .connected else {
            print("Not connected, message not sent:", message["type"] ?? "unknown")
            return
        }
        print("Sending signal:", message["type"] ?? "unknown")
        socket.emit("signal", message)
    }

    func disconnect() {
        socket.disconnect()
        print("Socket disconnected")
    }
}
