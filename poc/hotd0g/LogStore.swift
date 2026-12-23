//
//  LogStore.swift
//  per0xide
//
//  Live log shown while a wallpaper is applied, removed or checked.
//

import Foundation
import Combine

enum LogLevel: String {
    case info, success, warning, error
}

struct LogEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let level: LogLevel
    let message: String

    var time: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

enum RunState: Equatable {
    case idle, running, success, failure
}

@MainActor
final class LogStore: ObservableObject {
    static let shared = LogStore()

    @Published var sheetPresented = false
    @Published var title = "Log"
    @Published var entries: [LogEntry] = []
    @Published var state: RunState = .idle
    @Published var summary: String?

    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("GestaltX.worse_query.log"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let message = note.userInfo?["message"] as? String ?? ""
            guard !message.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.append(LogEntry(level: .info, message: message))
            }
        }
    }

    /// Opens the log window and starts a new run.
    func begin(_ title: String) {
        self.title = title
        entries = []
        summary = nil
        state = .running
        sheetPresented = true
    }

    func log(_ message: String, level: LogLevel = .info) {
        append(LogEntry(level: level, message: message))
    }

    /// Adds a line without opening the log window.
    func record(_ message: String, level: LogLevel = .info) {
        append(LogEntry(level: level, message: message))
    }

    private func append(_ entry: LogEntry) {
        entries.append(entry)
        if entries.count > 1200 {
            entries.removeFirst(entries.count - 1200)
        }
    }

    func finish(success: Bool, summary: String) {
        self.summary = summary
        state = success ? .success : .failure
        log(success ? "Result: SUCCESS. \(summary)" : "Result: FAILED. \(summary)",
            level: success ? .success : .error)
        if !sheetPresented { sheetPresented = true }
    }

    func reset() {
        entries = []
        summary = nil
        state = .idle
        title = "Log"
    }
}
