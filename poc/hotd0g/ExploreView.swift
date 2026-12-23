//
//  ExploreView.swift
//  per0xide
//

import SwiftUI

struct ExploreView: View {
    @EnvironmentObject private var library: WallpaperStore
    @EnvironmentObject private var explore: ExploreStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Picker("Source", selection: $explore.filter) {
                        ForEach(ExploreFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)

                    HStack {
                        Text(explore.statusLine.isEmpty ? "Cowabunga + CAPlayground" : explore.statusLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if explore.loading {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .padding(.horizontal)

                    if explore.loading && explore.items.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.4)
                            Text("Loading wallpapers...")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 70)
                    } else if explore.items.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 40))
                                .foregroundStyle(.secondary)
                            Text("No wallpapers loaded")
                                .font(.headline)
                            Button("Try Again") {
                                Task { await explore.load() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 60)
                    } else if explore.filtered.isEmpty {
                        Text("No wallpapers match your search.")
                            .foregroundStyle(.secondary)
                            .padding(.top, 50)
                    } else {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 154), spacing: 14)],
                            spacing: 16
                        ) {
                            ForEach(explore.filtered) { item in
                                ExploreCard(
                                    item: item,
                                    downloading: explore.downloading.contains(item.id),
                                    downloaded: library.packs.contains(where: { $0.originID == item.id }),
                                    onDownload: {
                                        Task { await explore.download(item, library: library) }
                                    }
                                )
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom)
                    }
                }
                .padding(.top, 6)
            }
            .navigationTitle("Explore")
            .searchable(text: $explore.query, prompt: "Search wallpapers")
            .refreshable {
                await explore.load()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await explore.load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(explore.loading)
                }
            }
            .task {
                if explore.items.isEmpty {
                    await explore.load()
                }
            }
            .alert(
                "Explore",
                isPresented: Binding(
                    get: { explore.alertMessage != nil },
                    set: { if !$0 { explore.alertMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { explore.alertMessage = nil }
            } message: {
                Text(explore.alertMessage ?? "")
            }
        }
    }
}

struct ExploreCard: View {
    let item: ExploreWallpaper
    let downloading: Bool
    let downloaded: Bool
    let onDownload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                Color.secondary.opacity(0.2)
                remotePreview
                LinearGradient(
                    colors: [.clear, .black.opacity(0.86)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        Text(item.source.rawValue)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(sourceColor.opacity(0.9))
                            .clipShape(Capsule())
                        if let author = item.author, !author.isEmpty {
                            Text(author)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                        }
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button(action: onDownload) {
                    Group {
                        if downloading {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: downloaded ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                                .font(.title2)
                                .foregroundStyle(downloaded ? Color.green : Color.white)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
                }
                .disabled(downloading || downloaded)
                .padding(8)
            }

            if let description = item.description, !description.isEmpty {
                Text(description)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
            }
        }
    }

    private var sourceColor: Color {
        switch item.source {
        case .cowabunga: return .orange
        case .caplayground: return .purple
        }
    }

    @ViewBuilder private var remotePreview: some View {
        if let url = item.previewURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                case .failure:
                    placeholder
                case .empty:
                    ZStack {
                        Color.secondary.opacity(0.15)
                        ProgressView()
                    }
                @unknown default:
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.45), Color.purple.opacity(0.4)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "photo")
                .font(.largeTitle)
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}

#Preview {
    ExploreView()
        .environmentObject(WallpaperStore())
        .environmentObject(ExploreStore())
}
