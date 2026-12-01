import CryptoKit
import Foundation

/// Process-level configuration. Env overrides keep test runs isolated from real data:
/// INKWELL_NOTES_DIR, INKWELL_STATE_DIR, INKWELL_DEFAULTS_SUITE, INKWELL_AUTOMATION=1, INKWELL_AUTOMATION_PORT.
struct LaunchEnvironment {
    private static let legacyBundleID = "sh.davis7.basicnotes"
    private static let legacyStateDirName = "BasicNotes"
    private static let migratedFlagKey = "migratedFromBasicNotes"
    private static let migratedFoldersKey = "migratedBasicNotesFolders"
    private static let failedFoldersKey = "failedBasicNotesFolders"
    private static let failedFolderListKey = "failedBasicNotesFolderList"
    private static let legacyPrefKeys = [
        "notesFolder", "hotkeys", "vimEnabled", "hideFromCapture", "panelGeometry", "pageZoom", "hasLaunched", "loginItemAutoRegistered",
    ]

    var notesDirOverride: URL?
    var stateRoot: URL
    var defaults: UserDefaults
    var automationPort: UInt16?
    /// Dev/test run (INKWELL_AUTOMATION=1 or a custom defaults suite): don't touch system-wide state like login items.
    var isIsolated = false
    /// True when `stateRoot` is the default `~/Library/Application Support/Inkwell` directory (no `INKWELL_STATE_DIR`).
    var usesDefaultStateRoot = true

    static func current() -> LaunchEnvironment {
        let env = ProcessInfo.processInfo.environment
        let path: (String) -> URL? = { key in
            env[key].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let suite = env["INKWELL_DEFAULTS_SUITE"].flatMap { $0.isEmpty ? nil : UserDefaults(suiteName: $0) }
        let automation = env["INKWELL_AUTOMATION"] == "1"
        let stateOverride = path("INKWELL_STATE_DIR")
        return LaunchEnvironment(
            notesDirOverride: path("INKWELL_NOTES_DIR"),
            stateRoot: stateOverride ?? appSupport.appendingPathComponent("Inkwell", isDirectory: true),
            defaults: suite ?? .standard,
            automationPort: automation ? UInt16(env["INKWELL_AUTOMATION_PORT"] ?? "") ?? 47823 : nil,
            isIsolated: automation || !(env["INKWELL_DEFAULTS_SUITE"] ?? "").isEmpty,
            usesDefaultStateRoot: stateOverride == nil)
    }

    var isAutomation: Bool { automationPort != nil }

    /// True for a real user launch using default notes/state/defaults (no test/env overrides).
    var allowsLegacyMigration: Bool { !isIsolated && usesDefaultStateRoot && notesDirOverride == nil }

    /// One-shot upgrade from Basic Notes (`sh.davis7.basicnotes`): copies missing preferences (per key) and
    /// per-folder `state.json` (pins, history, frecency) before `Preferences` reads first-launch state.
    /// Skipped whenever any override/isolation env var is active, and only marked complete once an eligible pass succeeds.
    func migrateLegacyBasicNotesIfNeeded() {
        guard allowsLegacyMigration, !defaults.bool(forKey: Self.migratedFlagKey) else { return }

        if let legacy = defaults.persistentDomain(forName: Self.legacyBundleID) {
            var copied = 0
            for key in Self.legacyPrefKeys where defaults.object(forKey: key) == nil && legacy[key] != nil {
                defaults.set(legacy[key], forKey: key)
                copied += 1
            }
            if copied > 0 {
                if defaults.object(forKey: "hasLaunched") == nil { defaults.set(true, forKey: "hasLaunched") }
                Log.info("migration: copied \(copied) preference(s) from \(Self.legacyBundleID)")
            }
        }

        let fm = FileManager.default
        let legacyFolders = stateRoot.deletingLastPathComponent()
            .appendingPathComponent(Self.legacyStateDirName, isDirectory: true)
            .appendingPathComponent("folders", isDirectory: true)
        var handled = Set(defaults.stringArray(forKey: Self.migratedFoldersKey) ?? [])
        var failedFolders = Set(defaults.stringArray(forKey: Self.failedFoldersKey) ?? [])
        let retryingAfterListFailure = defaults.bool(forKey: Self.failedFolderListKey)
        var copyFailed = 0
        do {
            let entries = try fm.contentsOfDirectory(atPath: legacyFolders.path)
            defaults.removeObject(forKey: Self.failedFolderListKey)
            var migratedStates = 0
            for folderKey in entries where !folderKey.hasPrefix(".") && !handled.contains(folderKey) {
                let src = legacyFolders.appendingPathComponent(folderKey, isDirectory: true).appendingPathComponent("state.json")
                let dstDir = stateRoot.appendingPathComponent("folders/\(folderKey)", isDirectory: true)
                let dst = dstDir.appendingPathComponent("state.json")
                let shouldMergeRetry = failedFolders.contains(folderKey) || retryingAfterListFailure
                do {
                    if !fm.fileExists(atPath: dst.path) {
                        let legacyData = try Data(contentsOf: src)
                        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
                        try legacyData.write(to: dst, options: .atomic)
                        migratedStates += 1
                    } else if shouldMergeRetry {
                        let legacyData = try Data(contentsOf: src)
                        let currentData = try Data(contentsOf: dst)
                        if let merged = AppState.mergeLegacyState(legacyData, into: currentData) {
                            try merged.write(to: dst, options: .atomic)
                            migratedStates += 1
                        }
                    }
                    handled.insert(folderKey)
                    failedFolders.remove(folderKey)
                } catch where Self.isAbsent(src.path) {
                    handled.insert(folderKey)
                    failedFolders.remove(folderKey)
                } catch {
                    copyFailed += 1
                    failedFolders.insert(folderKey)
                    Log.warn("migration: couldn't copy state for \(folderKey): \(error.localizedDescription)")
                }
            }
            if migratedStates > 0 { Log.info("migration: migrated \(migratedStates) folder state file(s) from \(Self.legacyStateDirName)") }
        } catch where Self.isAbsent(legacyFolders.path) {
            defaults.removeObject(forKey: Self.failedFolderListKey)
        } catch {
            copyFailed += 1
            defaults.set(true, forKey: Self.failedFolderListKey)
            Log.warn("migration: couldn't read \(legacyFolders.path): \(error.localizedDescription)")
        }

        if copyFailed == 0 {
            defaults.set(true, forKey: Self.migratedFlagKey)
            defaults.removeObject(forKey: Self.migratedFoldersKey)
            defaults.removeObject(forKey: Self.failedFoldersKey)
            defaults.removeObject(forKey: Self.failedFolderListKey)
        } else {
            defaults.set(Array(handled).sorted(), forKey: Self.migratedFoldersKey)
            defaults.set(Array(failedFolders).sorted(), forKey: Self.failedFoldersKey)
        }
    }

    /// Where unsaved text goes when it can't be saved (quit): `<state>/recovery`, then fallbacks for an unwritable
    /// state dir — `~/Library/Caches/<bundle id>/recovery/<key>`, then the temporary directory. Keyed by the state
    /// root so isolated (test) instances never import each other's text.
    var recoveryDirectories: [URL] {
        Self.recoveryDirs(stateRoot: stateRoot, bundleID: Bundle.main.bundleIdentifier ?? "sh.davis7.inkwell")
    }

    /// Launch imports from our recovery dirs plus (on default, non-overridden launches) any leftover Basic Notes recovery dirs.
    var recoveryImportDirectories: [URL] {
        guard allowsLegacyMigration else { return recoveryDirectories }
        let legacyRoot = stateRoot.deletingLastPathComponent().appendingPathComponent(Self.legacyStateDirName, isDirectory: true)
        return recoveryDirectories + Self.recoveryDirs(stateRoot: legacyRoot, bundleID: Self.legacyBundleID)
    }

    private static func recoveryDirs(stateRoot: URL, bundleID: String) -> [URL] {
        let fm = FileManager.default
        let key = Self.key(stateRoot.standardizedFileURL.path)
        var dirs = [stateRoot.appendingPathComponent("recovery", isDirectory: true)]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            dirs.append(caches.appendingPathComponent("\(bundleID)/recovery/\(key)", isDirectory: true))
        }
        dirs.append(fm.temporaryDirectory.appendingPathComponent("\(bundleID)-recovery/\(key)", isDirectory: true))
        return dirs
    }

    /// True only when POSIX `stat` confirms the path (or an ancestor) genuinely does not exist — not when a parent
    /// directory is inaccessible (`EACCES`), which Foundation's `FileManager` can collapse into `fileReadNoSuchFile`.
    private static func isAbsent(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    private static func key(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// State + search index are per notes folder (note ids are only unique within a folder).
    func stateDirectory(for notesFolder: URL) -> URL {
        let key = Self.key(notesFolder.standardizedFileURL.path)
        let dir = stateRoot.appendingPathComponent("folders/\(key)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
