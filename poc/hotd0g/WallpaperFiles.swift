//
//  WallpaperFiles.swift
//  per0xide
//
//  File hashing, safe ZIP extraction, descriptor discovery and preview thumbnails.
//  Descriptor conventions follow GestaltX, blobswap and Flake. See CREDITS.md.
//

import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation

enum FileTree {
    static let maximumFile = 256 * 1024 * 1024
    static let maximumTotal = 768 * 1024 * 1024

    static func normalizedPath(_ path: String) -> String {
        path.hasPrefix("/var/") ? "/private" + path : path
    }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func snapshot(_ root: URL) throws -> [String: String] {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            throw EngineError.invalidArchive("Could not read \(root.lastPathComponent).")
        }

        let base = normalizedPath(root.standardizedFileURL.path)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let prefix = "/" + base + "/"

        var result: [String: String] = [:]
        var count = 0

        for case let url as URL in iterator {
            count += 1
            guard count <= 4000 else {
                throw EngineError.invalidArchive("Too many files in a descriptor.")
            }
            let values = try url.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            )
            guard values.isSymbolicLink != true else {
                throw EngineError.invalidArchive("Links are not allowed in a wallpaper pack.")
            }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else { continue }

            let child = normalizedPath(url.standardizedFileURL.path)
            guard child.hasPrefix(prefix) else {
                throw EngineError.invalidArchive("The pack contains an unsafe path.")
            }
            let relative = String(child.dropFirst(prefix.count))
            result[relative] = try digest(url)
        }
        return result
    }

    static func totalSize(_ root: URL) throws -> Int {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else { return 0 }

        var total = 0
        for case let url as URL in iterator {
            let values = try url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            guard values.isSymbolicLink != true else {
                throw EngineError.invalidArchive("Links are not allowed in a wallpaper pack.")
            }
            if values.isRegularFile == true {
                total += values.fileSize ?? 0
            }
        }
        return total
    }
}

enum ZipExtractor {
    private static func safeRelative(_ path: String) throws -> String {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.contains("\0") else {
            throw EngineError.invalidArchive("The archive contains an unsafe path.")
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              path.utf8.count < 1024 else {
            throw EngineError.invalidArchive("The archive contains an unsafe path.")
        }
        return path
    }

    static func extract(_ source: URL, into root: URL) throws {
        let fm = FileManager.default
        let archive: Archive
        do {
            archive = try Archive(url: source, accessMode: .read)
        } catch {
            throw EngineError.invalidArchive("Invalid tendies or zip file: \(error.localizedDescription)")
        }

        guard !fm.fileExists(atPath: root.path) else {
            throw EngineError.invalidArchive("Extraction folder already exists.")
        }

        var seen = Set<String>()
        var expected: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            let raw = entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            _ = try safeRelative(raw)
            guard entry.type != .symlink,
                  seen.insert(raw.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  count <= 4000,
                  entry.uncompressedSize <= UInt64(FileTree.maximumFile) else {
                throw EngineError.invalidArchive("The archive contains links, duplicates or too many files.")
            }
            expected += entry.uncompressedSize
            guard expected <= UInt64(FileTree.maximumTotal) else {
                throw EngineError.invalidArchive("The archive is too big.")
            }
        }

        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        var successful = false
        defer { if !successful { try? fm.removeItem(at: root) } }
        var total: UInt64 = 0

        for entry in archive {
            let raw = entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            let relative = try safeRelative(raw)
            let target = root.appendingPathComponent(relative)

            if entry.type == .directory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }

            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: target.path, contents: nil) else {
                throw EngineError.invalidArchive("Could not write \(relative).")
            }
            let handle = try FileHandle(forWritingTo: target)
            var extracted: UInt64 = 0
            do {
                let crc = try archive.extract(entry, bufferSize: 64 * 1024) { data in
                    extracted += UInt64(data.count)
                    total += UInt64(data.count)
                    guard extracted <= UInt64(FileTree.maximumFile),
                          total <= UInt64(FileTree.maximumTotal) else {
                        throw EngineError.invalidArchive("The archive is too big.")
                    }
                    try handle.write(contentsOf: data)
                }
                try handle.close()
                guard crc == entry.checksum, extracted == entry.uncompressedSize else {
                    throw EngineError.invalidArchive("CRC or size mismatch in \(entry.path).")
                }
            } catch {
                try? handle.close()
                throw error
            }
        }
        successful = true
    }
}

enum WallpaperPackages {
    private static let containerNames = Set([
        "descriptor", "descriptors", "ordered-descriptor", "ordered-descriptors",
        "video-descriptor", "video-descriptors", "mercury", "mercury-descriptor", "mercury-descriptors"
    ])

    static func findDescriptors(in root: URL) throws -> [(URL, WallpaperProviderKind)] {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw EngineError.descriptorNotFound
        }

        var result: [(URL, WallpaperProviderKind)] = []
        for case let folder as URL in iterator {
            if folder.pathComponents.contains("__MACOSX") || folder.lastPathComponent.hasPrefix(".") {
                iterator.skipDescendants()
                continue
            }
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let allNames = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            let names = allNames.filter { !$0.hasPrefix(".") }
            let identifies = names.contains("com.apple.posterkit.provider.descriptor.identifier")
            let parentName = folder.deletingLastPathComponent().lastPathComponent.lowercased()
            let hasRegularFile = names.contains { name in
                (try? folder.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
            let childOfContainer = containerNames.contains(parentName) && hasRegularFile
            guard identifies || childOfContainer else { continue }

            let lower = folder.path.lowercased()
            let provider: WallpaperProviderKind
            if lower.contains("mercury") {
                provider = .mercury
            } else if lower.contains("video") || lower.contains("photosposter") || names.contains("VideoCAML") {
                provider = .video
            } else {
                provider = .collections
            }
            result.append((folder, provider))
            iterator.skipDescendants()
        }

        guard !result.isEmpty, result.count <= 30 else {
            throw EngineError.descriptorNotFound
        }
        return result
    }

    static func removeJunk(in folder: URL) {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return }
        var junk: [URL] = []
        for case let url as URL in iterator {
            let name = url.lastPathComponent
            if name == ".DS_Store" || name.hasPrefix("._") || url.pathComponents.contains("__MACOSX") {
                junk.append(url)
            }
        }
        for url in junk.reversed() {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? fm.removeItem(at: url)
            }
        }
    }

    private static func setPlistValue(_ url: URL, key: String, value: Any, format: PropertyListSerialization.PropertyListFormat) throws {
        let data = try Data(contentsOf: url)
        guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw EngineError.verificationFailed("Bad plist: \(url.lastPathComponent)")
        }
        plist[key] = value
        let updated = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
        try updated.write(to: url, options: .atomic)
    }

    static func randomize(_ folder: URL) throws {
        let number = Int.random(in: 100_000...9_999_999)
        guard let iterator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else { return }

        for case let url as URL in iterator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            switch url.lastPathComponent {
            case "com.apple.posterkit.provider.descriptor.identifier":
                try Data(String(number).utf8).write(to: url, options: .atomic)
            case "com.apple.posterkit.provider.contents.userInfo":
                try setPlistValue(url, key: "wallpaperRepresentingIdentifier", value: number, format: .binary)
            case "Wallpaper.plist":
                try setPlistValue(url, key: "identifier", value: number, format: .binary)
            default:
                break
            }
        }
    }

    /// Flake's iOS 27 Clownfish fix. It renames wallpaper content and updates the plist
    /// so iOS 27 can load the wallpaper after it is installed.
    static func clownfishFor27(_ folder: URL) throws {
        let fm = FileManager.default
        let versions = folder.appendingPathComponent("versions", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: versions.path, isDirectory: &isDir), isDir.boolValue else { return }

        let versionDirs = try fm.contentsOfDirectory(
            at: versions, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ).filter { $0.hasDirectoryPath }

        for version in versionDirs {
            let contents = version.appendingPathComponent("contents", isDirectory: true)
            var contentsIsDir: ObjCBool = false
            guard fm.fileExists(atPath: contents.path, isDirectory: &contentsIsDir), contentsIsDir.boolValue else { continue }

            let target = contents.appendingPathComponent("7420.Clownfish-393w-852h@3x~iphone.wallpaper")
            let items = try fm.contentsOfDirectory(at: contents, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            for item in items {
                let ext = item.pathExtension.lowercased()
                guard ext == "wallpaper" || ext == "iphone" else { continue }
                if item.lastPathComponent == target.lastPathComponent { continue }
                if fm.fileExists(atPath: target.path) { continue }
                try fm.moveItem(at: item, to: target)
            }

            guard fm.fileExists(atPath: target.path) else { continue }
            let userInfo = contents.appendingPathComponent("com.apple.posterkit.provider.contents.userInfo")
            if fm.fileExists(atPath: userInfo.path) {
                try setPlistValue(userInfo, key: "wallpaperRepresentingFileName", value: target.lastPathComponent, format: .binary)
            }
        }
    }

    static func providerPaths(root: URL, provider: WallpaperProviderKind, logs: LogStore? = nil) throws -> [String] {
        let fm = FileManager.default
        let base = "Library/Application Support/PRBPosterExtensionDataStore"
        let store = root.appendingPathComponent(base, isDirectory: true)
        var storeIsDir: ObjCBool = false
        guard fm.fileExists(atPath: store.path, isDirectory: &storeIsDir), storeIsDir.boolValue else {
            throw EngineError.providerMissing(provider.displayName)
        }

        let versions = (try fm.contentsOfDirectory(atPath: store.path))
            .compactMap(Int.init)
            .sorted(by: >)

        for version in versions {
            var paths: [String] = []
            for identifier in provider.identifiers {
                let relative = "\(base)/\(version)/Extensions/\(identifier)/descriptors"
                let url = root.appendingPathComponent(relative, isDirectory: true)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    paths.append(relative)
                }
            }
            if !paths.isEmpty {
                logs?.log("Found \(provider.displayName) under PRBPosterExtensionDataStore version \(version)")
                return paths
            }
        }
        throw EngineError.providerMissing(provider.displayName)
    }
}

enum WallpaperImages {
    static func png(_ data: Data, maxSize: Int = 640) -> Data? {
        guard data.count <= 24 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    static func thumbnail(in root: URL) -> Data? {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var candidates: [(URL, Int)] = []
        for case let url as URL in iterator {
            guard ["png", "jpg", "jpeg", "heic", "gif"].contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  (values.fileSize ?? Int.max) < 24 * 1024 * 1024 else { continue }
            candidates.append((url, values.fileSize ?? 0))
        }

        // The largest image is most likely a full wallpaper layer.
        candidates.sort { $0.1 > $1.1 }
        for (url, _) in candidates.prefix(8) {
            if let data = try? Data(contentsOf: url), let preview = png(data) {
                return preview
            }
        }
        return nil
    }
}
