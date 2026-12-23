//
//  Models.swift
//  per0xide
//

import Foundation

enum WallpaperProviderKind: String, Codable {
    case collections
    case mercury
    case video

    var displayName: String {
        switch self {
        case .collections: return "CollectionsPoster"
        case .mercury: return "MercuryPoster"
        case .video: return "PhotosPosterProvider"
        }
    }

    var identifiers: [String] {
        switch self {
        case .collections:
            return ["com.apple.WallpaperKit.CollectionsPoster", "com.apple.Posters.CollectionsPosterApp"]
        case .mercury:
            return ["com.apple.MercuryPoster"]
        case .video:
            return ["com.apple.PhotosUIPrivate.PhotosPosterProvider"]
        }
    }
}

struct WallpaperDescriptorRef: Codable {
    var folder: String
    var provider: WallpaperProviderKind
}

struct WallpaperInstallation: Codable {
    var relative: String
    var provider: WallpaperProviderKind
    var files: [String: String]
    var totalBytes: Int
    var committed: Bool
    var installedAt: Date
}

struct WallpaperPack: Codable, Identifiable {
    var id: UUID
    var name: String
    var source: String
    var author: String?
    var originID: String?
    var descriptors: [WallpaperDescriptorRef]
    var preview: String?
    var installations: [WallpaperInstallation]
    var importedAt: Date

    var isApplied: Bool { !installations.isEmpty }

    var previewFile: URL? {
        guard let preview, !preview.isEmpty else { return nil }
        return Per0xidePaths.packDirectory(id).appendingPathComponent(preview)
    }
}

struct PosterBoardDefaultsBackup: Codable {
    var existed: Bool
    var data: Data?
}

enum Per0xidePaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("per0xide", isDirectory: true)
    }

    static var wallpapers: URL {
        support.appendingPathComponent("Wallpapers", isDirectory: true)
    }

    static var backups: URL {
        support.appendingPathComponent("Backups", isDirectory: true)
    }

    static var defaultsBackup: URL {
        backups.appendingPathComponent("PosterBoardDefaults.plist")
    }

    static func packDirectory(_ id: UUID) -> URL {
        wallpapers.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func packFile(_ id: UUID) -> URL {
        packDirectory(id).appendingPathComponent("pack.json")
    }

    static func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: wallpapers, withIntermediateDirectories: true)
        try? fm.createDirectory(at: backups, withIntermediateDirectories: true)
    }
}
