//
//  SettingsView.swift
//  per0xide
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: WallpaperStore
    @ObservedObject private var logs = LogStore.shared
    @State private var confirmRestore = false

    private var osString: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Access") {
                    LabeledContent("Backend", value: "hotd0g \(GXHotd0gAccess.backendTag())")
                    LabeledContent("Supported", value: GXHotd0gAccess.supported() ? "Yes" : "No")
                    LabeledContent("iOS", value: osString)
                    Button("Run Access Check") {
                        library.checkAccess()
                    }
                    Button("Open PosterBoard") {
                        library.openPosterBoard()
                    }
                }

                Section("Wallpapers") {
                    Button("Restore Original Wallpapers", role: .destructive) {
                        confirmRestore = true
                    }
                    Text("This removes only folders installed by per0xide. It also restores the saved PosterBoard settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Logs") {
                    if logs.entries.isEmpty {
                        Text("No logs yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(logs.entries.suffix(40).map { "\($0.time) \($0.message)" }.joined(separator: "\n"))
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Button("Open Log") {
                            logs.sheetPresented = true
                        }
                        .disabled(logs.entries.isEmpty)
                        Spacer()
                        Button("Clear", role: .destructive) {
                            logs.reset()
                        }
                        .disabled(logs.entries.isEmpty)
                    }
                }

                Section("Credits") {
                    Link(destination: URL(string: "https://github.com/lostfnm/hotd0g")!) {
                        creditRow("lostfnm", "hotd0g sandbox escape")
                    }
                    Link(destination: URL(string: "https://github.com/huami1314/GestaltX")!) {
                        creditRow("huamidev", "GestaltX app shell and safe apply flow")
                    }
                    Link(destination: URL(string: "https://github.com/rooootdev/blobswap")!) {
                        creditRow("rooootdev", "blobswap PosterBoard paths")
                    }
                    Link(destination: URL(string: "https://github.com/squairdev/Flake")!) {
                        creditRow("squairdev", "Flake Explore tab and iOS 27 Clownfish fix")
                    }
                    Link(destination: URL(string: "https://github.com/SerStars/Nugget-Wallpapers")!) {
                        creditRow("SerStars", "Cowabunga wallpaper feed")
                    }
                    Link(destination: URL(string: "https://github.com/leminlimez/Pocket-Poster")!) {
                        creditRow("leminlimez", "Pocket Poster and Cowabunga API")
                    }
                    Link(destination: URL(string: "https://github.com/CAPlayground/wallpapers")!) {
                        creditRow("CAPlayground", "CAPlayground wallpaper feed")
                    }
                    Link(destination: URL(string: "https://github.com/nxtcoreee3/Bad-Poster")!) {
                        creditRow("nxtcoreee3", "Bad Poster combined feed idea")
                    }
                }

                Section("About") {
                    LabeledContent("App", value: "per0xide")
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Text("per0xide is licensed under GPL-3.0. The full license is in the repository LICENSE file.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog(
                "Restore original wallpapers?",
                isPresented: $confirmRestore,
                titleVisibility: .visible
            ) {
                Button("Restore Originals", role: .destructive) {
                    library.restoreOriginals()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes every wallpaper folder installed by per0xide and restores the saved PosterBoard settings.")
            }
        }
    }

    private func creditRow(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .foregroundStyle(.primary)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(WallpaperStore())
}
