//
//  WallpaperEngine.swift
//  per0xide
//
//  Uses the hotd0g access primitive from GestaltX, the PosterBoard descriptor layout
//  from blobswap, and the tracked apply/rollback model from GestaltX.
//

import Foundation
import Combine
import UIKit

enum EngineError: LocalizedError {
    case accessFailed(Int64, String)
    case posterBoardNotFound
    case providerMissing(String)
    case descriptorNotFound
    case invalidArchive(String)
    case verificationFailed(String)
    case changedOutside(String)

    var errorDescription: String? {
        switch self {
        case .accessFailed(let code, let detail):
            return "Could not get access to app containers (\(detail), code \(code))."
        case .posterBoardNotFound:
            return "Could not find the PosterBoard container."
        case .providerMissing(let name):
            return "Could not find the \(name) folder in PosterBoard."
        case .descriptorNotFound:
            return "No compatible wallpaper descriptors were found in this pack."
        case .invalidArchive(let reason):
            return reason
        case .verificationFailed(let reason):
            return reason
        case .changedOutside(let path):
            return "This wallpaper was changed outside per0xide, so it was not removed: \(path)"
        }
    }
}

@MainActor
final class WallpaperStore: ObservableObject {
    @Published var packs: [WallpaperPack] = []
    @Published var errorMessage: String?

    let logs = LogStore.shared
    private let fm = FileManager.default

    init() {
        Per0xidePaths.ensureDirectories()
        loadPacks()
    }

    private func loadPacks() {
        do {
            let urls = try fm.contentsOfDirectory(
                at: Per0xidePaths.wallpapers,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            var loaded: [WallpaperPack] = []
            for url in urls where url.hasDirectoryPath {
                let file = url.appendingPathComponent("pack.json")
                guard fm.fileExists(atPath: file.path) else { continue }
                if let pack = try? JSONDecoder().decode(WallpaperPack.self, from: Data(contentsOf: file)) {
                    loaded.append(pack)
                }
            }
            packs = loaded.sorted { $0.importedAt > $1.importedAt }
        } catch {
            packs = []
        }
    }

    private func savePack(_ pack: WallpaperPack) throws {
        let directory = Per0xidePaths.packDirectory(pack.id)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(pack)
        try data.write(to: Per0xidePaths.packFile(pack.id), options: .atomic)
    }

    // MARK: - Import

    /// Copies a document chosen from Files into app storage with file coordination,
    /// then imports it. This works for local files and iCloud placeholders.
    @discardableResult
    func importPickedFile(_ source: URL) throws -> WallpaperPack {
        let name = source.deletingPathExtension().lastPathComponent
        logs.log("Importing \(source.lastPathComponent) from Files")

        let temp = fm.temporaryDirectory.appendingPathComponent("per0xide-picked-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appendingPathComponent(source.lastPathComponent)

        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do {
                try fm.copyItem(at: readable, to: copy)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }

        do {
            let pack = try importArchive(from: copy, name: name, sourceLabel: "Files", author: nil)
            logs.log("Imported \(pack.name) with \(pack.descriptors.count) descriptor(s).", level: .success)
            return pack
        } catch {
            logs.log("Import failed: \(error.localizedDescription)", level: .error)
            throw error
        }
    }

    @discardableResult
    func importArchive(
        from source: URL,
        name: String,
        sourceLabel: String,
        author: String?,
        originID: String? = nil,
        previewData: Data? = nil,
        previewExtension: String? = nil
    ) throws -> WallpaperPack {
        Per0xidePaths.ensureDirectories()
        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }

        let temp = fm.temporaryDirectory.appendingPathComponent("per0xide-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }

        let extracted = temp.appendingPathComponent("extracted", isDirectory: true)
        try ZipExtractor.extract(source, into: extracted)
        let descriptors = try WallpaperPackages.findDescriptors(in: extracted)

        let id = UUID()
        let staging = Per0xidePaths.wallpapers.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var saved = false
        defer { if !saved { try? fm.removeItem(at: staging) } }

        let isIOS27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        var pack = WallpaperPack(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Wallpaper" : name,
            source: sourceLabel,
            author: author,
            originID: originID,
            descriptors: [],
            preview: nil,
            installations: [],
            importedAt: Date()
        )

        for (index, entry) in descriptors.enumerated() {
            let folderName = UUID().uuidString
            let destination = staging.appendingPathComponent(folderName, isDirectory: true)
            try fm.copyItem(at: entry.0, to: destination)
            WallpaperPackages.removeJunk(in: destination)

            if entry.1 != .mercury {
                if isIOS27 {
                    try WallpaperPackages.clownfishFor27(destination)
                }
                try WallpaperPackages.randomize(destination)
            }

            let tree = try FileTree.snapshot(destination)
            guard !tree.isEmpty else {
                throw EngineError.verificationFailed("Descriptor \(index + 1) is empty.")
            }
            pack.descriptors.append(WallpaperDescriptorRef(folder: folderName, provider: entry.1))
        }

        var previewWritten = false
        if let previewData, !previewData.isEmpty, previewData.count <= 24 * 1024 * 1024,
           UIImage(data: previewData) != nil {
            if let png = WallpaperImages.png(previewData) {
                try png.write(to: staging.appendingPathComponent("Preview.png"), options: .atomic)
                pack.preview = "Preview.png"
            } else {
                var ext = (previewExtension ?? "png").lowercased()
                if !["png", "jpg", "jpeg", "gif", "heic"].contains(ext) { ext = "png" }
                let filename = "Preview.\(ext)"
                try previewData.write(to: staging.appendingPathComponent(filename), options: .atomic)
                pack.preview = filename
            }
            previewWritten = true
        }
        if !previewWritten, let thumbnail = WallpaperImages.thumbnail(in: staging) {
            try thumbnail.write(to: staging.appendingPathComponent("Preview.png"), options: .atomic)
            pack.preview = "Preview.png"
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(pack).write(to: staging.appendingPathComponent("pack.json"), options: .atomic)

        let final = Per0xidePaths.packDirectory(id)
        try fm.moveItem(at: staging, to: final)
        saved = true
        packs.insert(pack, at: 0)
        return pack
    }

    // MARK: - PosterBoard access

    private func withPosterBoardRoot<T>(_ body: (URL) throws -> T) throws -> T {
        let appRootPath = "/private/var/mobile/Containers/Data/Application"
        logs.log("Requesting access to \(appRootPath)")
        let handle = GXHotd0gAccess.acquirePath(appRootPath)
        guard handle >= 0 else {
            let detail = GXHotd0gAccess.description(forError: handle)
            logs.log("Access failed: \(detail) (code \(handle))", level: .error)
            throw EngineError.accessFailed(handle, detail)
        }
        defer { GXHotd0gAccess.releaseHandle(handle) }
        logs.log("Access granted (handle \(handle))", level: .success)

        if let grant = GXHotd0gAccess.diagnostics()["lastGrant"] as? [String: Any] {
            let route = grant["route"] as? String ?? "?"
            let token = grant["tokenClass"] as? String ?? "?"
            let resolved = grant["resolved"] as? String ?? "?"
            logs.log("Route: \(route), token: \(token), resolved: \(resolved)")
        }

        let appRoot = URL(fileURLWithPath: appRootPath, isDirectory: true)
        let children: [URL]
        do {
            children = try fm.contentsOfDirectory(
                at: appRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
        } catch {
            logs.log("Could not list app containers: \(error.localizedDescription)", level: .error)
            throw error
        }
        logs.log("Scanning \(children.count) app containers for PosterBoard")

        for child in children {
            let store = child.appendingPathComponent("Library/Application Support/PRBPosterExtensionDataStore", isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: store.path, isDirectory: &isDir), isDir.boolValue {
                let versions = (try? fm.contentsOfDirectory(atPath: store.path))?.filter { Int($0) != nil } ?? []
                if !versions.isEmpty {
                    logs.log("PosterBoard container found: \(child.path)", level: .success)
                    return try body(child)
                }
            }
        }
        throw EngineError.posterBoardNotFound
    }

    private func refreshPosterBoard(root: URL, logs: LogStore) throws {
        let relative = "Library/Preferences/com.apple.PosterBoard.unprotectedUserDefaults.plist"
        let target = root.appendingPathComponent(relative)
        let backup = Per0xidePaths.defaultsBackup

        if !fm.fileExists(atPath: backup.path) {
            let existed = fm.fileExists(atPath: target.path)
            let data = existed ? try Data(contentsOf: target) : nil
            let record = PosterBoardDefaultsBackup(existed: existed, data: data)
            try fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoded = try PropertyListEncoder().encode(record)
            try encoded.write(to: backup, options: .atomic)
            logs.log("Saved original PosterBoard defaults (existed=\(existed), \(data?.count ?? 0) bytes)")
        } else {
            logs.log("Kept the existing PosterBoard defaults backup")
        }

        var values: [String: Any] = [:]
        if fm.fileExists(atPath: target.path) {
            let data = try Data(contentsOf: target)
            guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw EngineError.verificationFailed("PosterBoard defaults are not a dictionary.")
            }
            values = plist
        }
        values["PBF_RESET_FILE_PROTECTIONS"] = true
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: target, options: .atomic)
        logs.log("Set PBF_RESET_FILE_PROTECTIONS = true in \(relative)", level: .success)
    }

    private func restoreDefaultsBackup(root: URL, logs: LogStore) throws {
        let backup = Per0xidePaths.defaultsBackup
        guard fm.fileExists(atPath: backup.path) else {
            logs.log("No PosterBoard defaults backup to restore")
            return
        }
        let record = try PropertyListDecoder().decode(PosterBoardDefaultsBackup.self, from: Data(contentsOf: backup))
        let relative = "Library/Preferences/com.apple.PosterBoard.unprotectedUserDefaults.plist"
        let target = root.appendingPathComponent(relative)

        if record.existed, let original = record.data {
            try original.write(to: target, options: .atomic)
            logs.log("Restored original PosterBoard defaults (\(original.count) bytes)", level: .success)
        } else {
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            logs.log("Removed the PosterBoard defaults file created by per0xide", level: .success)
        }
        try fm.removeItem(at: backup)
        logs.log("Removed the PosterBoard defaults backup")
    }

    private func readIdentifier(root: URL, installation: WallpaperInstallation?) -> String? {
        guard let installation else { return nil }
        let target = root.appendingPathComponent(installation.relative, isDirectory: true)
        guard let iterator = fm.enumerator(at: target, includingPropertiesForKeys: nil, options: []) else { return nil }
        for case let url as URL in iterator where url.lastPathComponent == "com.apple.posterkit.provider.descriptor.identifier" {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private func removeInstallation(_ entry: WallpaperInstallation, root: URL, logs: LogStore) throws {
        let target = root.appendingPathComponent(entry.relative, isDirectory: true)
        let stage = target.deletingLastPathComponent()
            .appendingPathComponent(".per0xide-stage-" + target.lastPathComponent)

        if fm.fileExists(atPath: target.path) {
            let actual = try FileTree.snapshot(target)
            guard !entry.committed || actual == entry.files else {
                throw EngineError.changedOutside(entry.relative)
            }
            try fm.removeItem(at: target)
            logs.log("Removed \(entry.relative)")
        }
        if fm.fileExists(atPath: stage.path) {
            try? fm.removeItem(at: stage)
        }
    }

    private func validateInstallations(_ entries: [WallpaperInstallation], root: URL) throws {
        for entry in entries {
            let target = root.appendingPathComponent(entry.relative, isDirectory: true)
            guard fm.fileExists(atPath: target.path) else { continue }
            let actual = try FileTree.snapshot(target)
            guard !entry.committed || actual == entry.files else {
                throw EngineError.changedOutside(entry.relative)
            }
        }
    }

    // MARK: - Apply

    func apply(_ pack: WallpaperPack) async {
        guard let index = packs.firstIndex(where: { $0.id == pack.id }) else { return }
        var local = packs[index]

        logs.begin("Applying \(local.name)")
        logs.log("Wallpaper: \(local.name)")
        logs.log("Source: \(local.source)")
        if let author = local.author, !author.isEmpty { logs.log("Author: \(author)") }
        logs.log("Pack ID: \(local.id.uuidString)")
        logs.log("Descriptors: \(local.descriptors.count)")

        if local.isApplied {
            logs.log("This wallpaper is already installed. Open PosterBoard to select it.", level: .warning)
            logs.finish(success: true, summary: "\(local.name) is already installed.")
            return
        }

        do {
            try withPosterBoardRoot { root in
                do {
                    for (offset, descriptor) in local.descriptors.enumerated() {
                        let sourceFolder = Per0xidePaths.packDirectory(local.id).appendingPathComponent(descriptor.folder, isDirectory: true)
                        let hashes = try FileTree.snapshot(sourceFolder)
                        let bytes = try FileTree.totalSize(sourceFolder)
                        logs.log("Descriptor \(offset + 1)/\(local.descriptors.count): \(descriptor.provider.displayName), \(hashes.count) file(s), \(bytes) bytes")

                        let providerPaths = try WallpaperPackages.providerPaths(root: root, provider: descriptor.provider, logs: logs)
                        for providerPath in providerPaths {
                            let targetRelative = providerPath + "/" + UUID().uuidString
                            let target = root.appendingPathComponent(targetRelative, isDirectory: true)
                            let stage = target.deletingLastPathComponent()
                                .appendingPathComponent(".per0xide-stage-" + target.lastPathComponent)
                            guard !fm.fileExists(atPath: target.path), !fm.fileExists(atPath: stage.path) else {
                                throw EngineError.verificationFailed("Target already exists: \(targetRelative)")
                            }

                            local.installations.append(
                                WallpaperInstallation(
                                    relative: targetRelative,
                                    provider: descriptor.provider,
                                    files: hashes,
                                    totalBytes: bytes,
                                    committed: false,
                                    installedAt: Date()
                                )
                            )
                            try savePack(local)

                            logs.log("Copying into \(targetRelative)")
                            try fm.copyItem(at: sourceFolder, to: stage)
                            let stagedTree = try FileTree.snapshot(stage)
                            guard stagedTree == hashes else {
                                throw EngineError.verificationFailed("Staged files do not match the pack.")
                            }
                            try fm.moveItem(at: stage, to: target)
                            local.installations[local.installations.count - 1].committed = true
                            try savePack(local)
                            logs.log("Installed and hash-checked: \(targetRelative)", level: .success)
                        }
                    }

                    try refreshPosterBoard(root: root, logs: logs)

                    var verified = 0
                    for entry in local.installations {
                        let target = root.appendingPathComponent(entry.relative, isDirectory: true)
                        let actual = try FileTree.snapshot(target)
                        guard entry.committed, actual == entry.files else {
                            throw EngineError.verificationFailed("Installed folder did not verify: \(entry.relative)")
                        }
                        verified += 1
                    }
                    logs.log("PosterBoard verification: \(verified) installed folder(s) match the pack", level: .success)
                    if let identifier = readIdentifier(root: root, installation: local.installations.first) {
                        logs.log("Wallpaper identifier: \(identifier)")
                    }
                } catch {
                    logs.log("Apply error: \(error.localizedDescription)", level: .error)
                    logs.log("Rolling back this pack...", level: .warning)
                    for entry in local.installations.reversed() {
                        do {
                            try removeInstallation(entry, root: root, logs: logs)
                        } catch {
                            logs.log("Rollback warning: \(error.localizedDescription)", level: .warning)
                        }
                    }
                    local.installations = []
                    try? savePack(local)
                    throw error
                }
            }

            if let current = packs.firstIndex(where: { $0.id == local.id }) {
                packs[current] = local
            }
            logs.log("Success: \(local.name) is installed.", level: .success)
            logs.finish(success: true, summary: "\(local.name) is installed. Open PosterBoard and pick it in Wallpaper Gallery.")
        } catch {
            if let current = packs.firstIndex(where: { $0.id == local.id }) {
                packs[current] = local
            }
            logs.finish(success: false, summary: error.localizedDescription)
        }
    }

    // MARK: - Uninstall / delete

    func uninstall(_ pack: WallpaperPack) {
        guard let index = packs.firstIndex(where: { $0.id == pack.id }) else { return }
        var local = packs[index]
        logs.begin("Uninstalling \(local.name)")

        do {
            if !local.installations.isEmpty {
                try withPosterBoardRoot { root in
                    try validateInstallations(local.installations, root: root)
                    for entry in local.installations {
                        try removeInstallation(entry, root: root, logs: logs)
                    }
                }
            }
            local.installations = []
            try savePack(local)
            if let current = packs.firstIndex(where: { $0.id == local.id }) { packs[current] = local }
            logs.finish(success: true, summary: "\(local.name) was removed from PosterBoard. The pack stays in your library.")
        } catch {
            logs.finish(success: false, summary: error.localizedDescription)
        }
    }

    func deletePack(_ pack: WallpaperPack) {
        guard let index = packs.firstIndex(where: { $0.id == pack.id }) else { return }
        let local = packs[index]
        logs.begin("Deleting \(local.name)")

        do {
            if !local.installations.isEmpty {
                try withPosterBoardRoot { root in
                    try validateInstallations(local.installations, root: root)
                    for entry in local.installations {
                        try removeInstallation(entry, root: root, logs: logs)
                    }
                }
            }
            let directory = Per0xidePaths.packDirectory(local.id)
            if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
            packs.removeAll { $0.id == local.id }
            logs.finish(success: true, summary: "\(local.name) was removed from PosterBoard and deleted from your library.")
        } catch {
            logs.finish(success: false, summary: error.localizedDescription)
        }
    }

    // MARK: - Restore

    func restoreOriginals() {
        logs.begin("Restoring originals")
        let owned = packs
        let total = owned.reduce(0) { $0 + $1.installations.count }

        if total == 0 && !fm.fileExists(atPath: Per0xidePaths.defaultsBackup.path) {
            logs.log("No installed per0xide wallpapers were found")
            logs.finish(success: true, summary: "There was nothing to restore.")
            return
        }

        do {
            try withPosterBoardRoot { root in
                for pack in owned {
                    try validateInstallations(pack.installations, root: root)
                }
                for pack in owned {
                    for entry in pack.installations {
                        try removeInstallation(entry, root: root, logs: logs)
                    }
                }
                try restoreDefaultsBackup(root: root, logs: logs)
            }
            for index in packs.indices {
                packs[index].installations = []
                try savePack(packs[index])
            }
            let removed = total == 0 ? "Removed the saved PosterBoard settings." : "Removed \(total) installed folder(s) and restored PosterBoard settings."
            logs.finish(success: true, summary: removed)
        } catch {
            logs.finish(success: false, summary: error.localizedDescription)
        }
    }

    // MARK: - Settings helpers

    func checkAccess() {
        logs.begin("Access check")
        logs.log("Backend: hotd0g \(GXHotd0gAccess.backendTag())")
        logs.log("Supported: \(GXHotd0gAccess.supported() ? "yes" : "no")")
        let os = ProcessInfo.processInfo.operatingSystemVersion
        logs.log("iOS: \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")

        do {
            try withPosterBoardRoot { root in
                let store = root.appendingPathComponent("Library/Application Support/PRBPosterExtensionDataStore", isDirectory: true)
                let versions = (try? fm.contentsOfDirectory(atPath: store.path))?.filter { Int($0) != nil }.sorted(by: >) ?? []
                logs.log("PRBPosterExtensionDataStore versions: \(versions.joined(separator: ", "))")
                for provider in [WallpaperProviderKind.collections, .mercury, .video] {
                    if let paths = try? WallpaperPackages.providerPaths(root: root, provider: provider) {
                        logs.log("\(provider.displayName): \(paths.count) path(s)", level: .success)
                    } else {
                        logs.log("\(provider.displayName): not found", level: .warning)
                    }
                }
                logs.log("PosterBoard access is ready", level: .success)
            }
            logs.finish(success: true, summary: "PosterBoard is reachable and ready for wallpapers.")
        } catch {
            logs.finish(success: false, summary: error.localizedDescription)
        }
    }

    func openPosterBoard() {
        if openPosterBoardApp() {
            logs.record("Opened PosterBoard.")
        } else {
            errorMessage = "Could not open PosterBoard. Open it from your app switcher or home screen."
        }
    }
}

/// Opens PosterBoard through LaunchServices without linking private headers.
func openPosterBoardApp() -> Bool {
    guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
          let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject else {
        return false
    }
    _ = workspace.perform(NSSelectorFromString("openApplicationWithBundleID:"), with: "com.apple.PosterBoard")
    return true
}
