//
//  ContentView.swift
//  per0xide
//

import SwiftUI

struct ContentView: View {
    @StateObject private var library = WallpaperStore()
    @StateObject private var explore = ExploreStore()
    @ObservedObject private var logs = LogStore.shared
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            WallpaperLibraryView()
                .environmentObject(library)
                .tabItem {
                    Label("Wallpapers", systemImage: "photo.on.rectangle.angled")
                }
                .badge(library.packs.isEmpty ? 0 : library.packs.count)
                .tag(0)

            ExploreView()
                .environmentObject(library)
                .environmentObject(explore)
                .tabItem {
                    Label("Explore", systemImage: "safari")
                }
                .tag(1)

            SettingsView()
                .environmentObject(library)
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .tag(2)
        }
        .sheet(isPresented: $logs.sheetPresented) {
            ApplyLogView()
        }
        .onOpenURL { url in
            do {
                _ = try library.importPickedFile(url)
                selectedTab = 0
            } catch {
                library.errorMessage = "Import failed: \\(error.localizedDescription)"
            }
        }
        .alert(
            "per0xide",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { if !$0 { library.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
    }
}

#Preview {
    ContentView()
}
