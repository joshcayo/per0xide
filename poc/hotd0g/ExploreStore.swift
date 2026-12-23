//
//  ExploreStore.swift
//  per0xide
//
//  Loads wallpaper lists from Cowabunga (SerStars/Nugget-Wallpapers) and CAPlayground.
//

import Foundation
import Combine

enum ExploreSourceKind: String {
    case cowabunga = "Cowabunga"
    case caplayground = "CAPlayground"
}

enum ExploreFilter: String, CaseIterable, Identifiable {
    case all = "Both"
    case cowabunga = "Cowabunga"
    case caplayground = "CAPlayground"

    var id: String { rawValue }
}

struct ExploreWallpaper: Identifiable {
    let id: String
    let name: String
    let author: String?
    let description: String?
    let previewURL: URL?
    let downloadURL: URL
    let source: ExploreSourceKind
}

private struct FlexibleID: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) {
            value = String(number)
        } else if let text = try? container.decode(String.self) {
            value = text
        } else {
            value = ""
        }
    }
}

private struct CowabungaItem: Decodable {
    let id: FlexibleID?
    let name: String
    let description: String?
    let url: String
    let preview: String?
    let authors: String?
    let contest: String?
}

private struct CAPlaygroundPayload: Decodable {
    let base_url: String?
    let wallpapers: [CAPlaygroundItem]
}

private struct CAPlaygroundItem: Decodable {
    let name: String
    let id: FlexibleID?
    let creator: String?
    let description: String?
    let file: String
    let preview: String?
    let date: Double?
    let from: String?
}

@MainActor
final class ExploreStore: ObservableObject {
    @Published var items: [ExploreWallpaper] = []
    @Published var loading = false
    @Published var filter: ExploreFilter = .all
    @Published var query = ""
    @Published var downloading: Set<String> = []
    @Published var alertMessage: String?
    @Published var statusLine = ""

    private let cowabungaBase = "https://raw.githubusercontent.com/SerStars/Nugget-Wallpapers/refs/heads/main/"
    private let caplaygroundFallbackBase = "https://raw.githubusercontent.com/CAPlayground/wallpapers/refs/heads/main/"
    private let fm = FileManager.default

    var filtered: [ExploreWallpaper] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            let sourceOK = filter == .all
                || (filter == .cowabunga && item.source == .cowabunga)
                || (filter == .caplayground && item.source == .caplayground)
            guard sourceOK else { return false }
            guard !search.isEmpty else { return true }
            return item.name.localizedCaseInsensitiveContains(search)
                || (item.author ?? "").localizedCaseInsensitiveContains(search)
                || (item.description ?? "").localizedCaseInsensitiveContains(search)
        }
    }

    private func getData(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func resolveURL(base: String, path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let lower = path.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            return URL(string: path)
        }
        let baseWithSlash = base.hasSuffix("/") ? base : base + "/"
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let direct = URL(string: baseWithSlash + clean) { return direct }
        let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clean
        return URL(string: baseWithSlash + encoded)
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }

        let cowabunga = await fetchCowabunga()
        let caplayground = await fetchCAPlayground()

        var combined: [ExploreWallpaper] = []
        var errors: [String] = []

        if let error = cowabunga.error {
            errors.append("Cowabunga: \(error)")
        } else {
            combined.append(contentsOf: cowabunga.items)
        }
        if let error = caplayground.error {
            errors.append("CAPlayground: \(error)")
        } else {
            combined.append(contentsOf: caplayground.items)
        }

        items = combined.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        statusLine = "\(cowabunga.items.count) Cowabunga, \(caplayground.items.count) CAPlayground"
        if !errors.isEmpty {
            alertMessage = errors.joined(separator: "\n")
        }
    }

    private func fetchCowabunga() async -> (items: [ExploreWallpaper], error: String?) {
        var result: [ExploreWallpaper] = []
        var firstError: String?

        for feed in ["custom", "apple"] {
            do {
                let url = URL(string: cowabungaBase + "wallpapers-\(feed).json")!
                let data = try await getData(url)
                let decoded = try JSONDecoder().decode([CowabungaItem].self, from: data)
                for item in decoded {
                    guard let download = resolveURL(base: cowabungaBase, path: item.url) else { continue }
                    let preview = resolveURL(base: cowabungaBase, path: item.preview)
                    let key = item.id?.value ?? item.url
                    result.append(
                        ExploreWallpaper(
                            id: "cowabunga-\(feed)-\(key)-\(item.url)",
                            name: item.name,
                            author: item.authors,
                            description: item.description,
                            previewURL: preview,
                            downloadURL: download,
                            source: .cowabunga
                        )
                    )
                }
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        return (result, firstError)
    }

    private func fetchCAPlayground() async -> (items: [ExploreWallpaper], error: String?) {
        do {
            let url = URL(string: caplaygroundFallbackBase + "wallpapers.json")!
            let data = try await getData(url)
            let payload = try JSONDecoder().decode(CAPlaygroundPayload.self, from: data)
            let base = payload.base_url ?? caplaygroundFallbackBase

            var result: [ExploreWallpaper] = []
            for item in payload.wallpapers {
                guard let download = resolveURL(base: base, path: item.file) else { continue }
                let preview = resolveURL(base: base, path: item.preview)
                let key: String
                if let idValue = item.id?.value, !idValue.isEmpty {
                    key = idValue
                } else {
                    key = item.file
                }
                result.append(
                    ExploreWallpaper(
                        id: "caplayground-\(key)-\(item.file)",
                        name: item.name,
                        author: item.creator,
                        description: item.description,
                        previewURL: preview,
                        downloadURL: download,
                        source: .caplayground
                    )
                )
            }
            return (result, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    func download(_ item: ExploreWallpaper, library: WallpaperStore) async {
        guard !downloading.contains(item.id) else { return }
        downloading.insert(item.id)
        defer { downloading.remove(item.id) }

        let temp = fm.temporaryDirectory
            .appendingPathComponent("per0xide-download-\(UUID().uuidString)")
            .appendingPathExtension("tendies")
        defer { try? fm.removeItem(at: temp) }

        do {
            let fileData = try await getData(item.downloadURL)
            try fileData.write(to: temp, options: .atomic)

            var previewData: Data?
            var previewExtension: String?
            if let previewURL = item.previewURL {
                previewExtension = previewURL.pathExtension.lowercased()
                previewData = try? await getData(previewURL)
            }

            let pack = try library.importArchive(
                from: temp,
                name: item.name,
                sourceLabel: item.source.rawValue,
                author: item.author,
                originID: item.id,
                previewData: previewData,
                previewExtension: previewExtension
            )
            LogStore.shared.record("Downloaded \(pack.name) from \(item.source.rawValue).")
        } catch {
            alertMessage = "Could not download \(item.name): \(error.localizedDescription)"
        }
    }
}
