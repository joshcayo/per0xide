//
//  ApplyLogView.swift
//  per0xide
//

import SwiftUI

struct ApplyLogView: View {
    @ObservedObject private var logs = LogStore.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                Divider()
                logView
                Divider()
                footer
            }
            .navigationTitle("per0xide log")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(logs.state == .running)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                stateIcon
                VStack(alignment: .leading, spacing: 3) {
                    Text(logs.title)
                        .font(.headline)
                    Text(stateText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let summary = logs.summary, !summary.isEmpty {
                Text(summary)
                    .font(.callout)
                    .padding(.top, 2)
            }
        }
        .padding()
    }

    @ViewBuilder private var stateIcon: some View {
        switch logs.state {
        case .running:
            ProgressView()
                .scaleEffect(1.2)
                .frame(width: 30, height: 30)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.title)
                .foregroundStyle(.green)
        case .failure:
            Image(systemName: "xmark.octagon.fill")
                .font(.title)
                .foregroundStyle(.red)
        case .idle:
            Image(systemName: "list.bullet.rectangle")
                .font(.title)
                .foregroundStyle(.secondary)
        }
    }

    private var stateText: String {
        switch logs.state {
        case .idle: return "Ready"
        case .running: return "Working..."
        case .success: return "Done"
        case .failure: return "Failed"
        }
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if logs.entries.isEmpty {
                        Text("No log lines yet.")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    ForEach(logs.entries) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.time)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(entry.message)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(color(for: entry.level))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .id(entry.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .onChange(of: logs.entries.count) { _, _ in
                withAnimation {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .info: return .primary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var footer: some View {
        HStack {
            Button("Close") {
                logs.sheetPresented = false
            }
            .buttonStyle(.bordered)
            Spacer()
            if logs.state == .success {
                Button("Open PosterBoard") {
                    if openPosterBoardApp() {
                        logs.record("Opened PosterBoard.")
                    } else {
                        logs.log("Could not open PosterBoard. Open it from the app switcher.", level: .warning)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }
}

#Preview {
    ApplyLogView()
}
