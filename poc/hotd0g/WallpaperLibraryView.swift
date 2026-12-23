//
//  WallpaperLibraryView.swift
//  per0xide
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WallpaperLibraryView: View {
    @EnvironmentObject private var library: WallpaperStore
    @State private var importing = false
    @State private var packToDelete: WallpaperPack?
    @State private var confirmRestore = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if library.packs.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 154), spacing: 14)],
                        spacing: 16
                    ) {
                        ForEach(library.packs) { pack in
                            WallpaperPackCard(
                                pack: pack,
                                onApply: { Task { await library.apply(pack) } },
                                onUninstall: { library.uninstall(pack) },
                                onDelete: { packToDelete = pack }
                            )
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("per0xide")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Restore") {
                        confirmRestore = true
                    }
                    .disabled(library.packs.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importing = true
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                }
            }
            .fileImporter(
                isPresented: $importing,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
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
            .confirmationDialog(
                "Delete \(packToDelete?.name ?? "this pack")?",
                isPresented: Binding(
                    get: { packToDelete != nil },
                    set: { if !$0 { packToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let pack = packToDelete {
                    Button("Delete Pack", role: .destructive) {
                        library.deletePack(pack)
                        packToDelete = nil
                    }
                }
                Button("Cancel", role: .cancel) { packToDelete = nil }
            } message: {
                Text("This uninstalls the pack if needed, then deletes it from your library.")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("No wallpapers yet")
                .font(.title3.weight(.semibold))
            Text("Import a .tendies or .zip pack, or download one from Explore.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                importing = true
            } label: {
                Label("Import from Files", systemImage: "folder")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            library.errorMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let name = url.deletingPathExtension().lastPathComponent
            do {
                let pack = try library.importArchive(
                    from: url,
                    name: name,
                    sourceLabel: "Files",
                    author: nil
                )
                LogStore.shared.record("Imported \(pack.name) with \(pack.descriptors.count) descriptor(s).")
            } catch {
                library.errorMessage = "Import failed: \(error.localizedDescription)"
            }
        }
    }
}

struct WallpaperPackCard: View {
    let pack: WallpaperPack
    let onApply: () -> Void
    let onUninstall: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottom) {
                Color.secondary.opacity(0.2)
                preview
                LinearGradient(
                    colors: [.clear, .black.opacity(0.86)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .topLeading) {
                if pack.isApplied {
                    Text("APPLIED")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.green.opacity(0.9))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                        .padding(8)
                }
            }

            HStack(spacing: 8) {
                if pack.isApplied {
                    Button("Uninstall", action: onUninstall)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Spacer(minLength: 0)
                    Menu {
                        Button("Delete Pack", role: .destructive, action: onDelete)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button("Apply", action: onApply)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Spacer(minLength: 0)
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private var subtitle: String {
        if let author = pack.author, !author.isEmpty {
            return "\(pack.source) · \(author)"
        }
        return pack.source
    }

    @ViewBuilder private var preview: some View {
        if let url = pack.previewFile, let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color.accentColor.opacity(0.55), Color.purple.opacity(0.45)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "photo")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

#Preview {
    WallpaperLibraryView()
        .environmentObject(WallpaperStore())
}
