import Foundation

/// Installs NS2 Bridge's helper *into* a game, in place — no copies of the game.
///
/// The helper is added next to the game's own bundled SDL library, and that library gets one weak
/// load command for it. The game's main executable is only re-signed when macOS would otherwise refuse
/// the modified SDL library (hardened runtime *without* the disable-library-validation entitlement).
/// Originals are backed up to ~/Library/Application Support/NS2Bridge/Backups/<bundle id>/ and
/// `uninstall` puts them back exactly.
public enum GameInstaller {
    public static let helperName = "ns2rumble.dylib"
    public static let loadPath = "@loader_path/ns2rumble.dylib"

    public enum InstallError: Error, CustomStringConvertible {
        case notAnApp
        case noBundledSDL
        case noHeaderSpace
        case permission(String)
        case failed(String)

        public var description: String {
            switch self {
            case .notAnApp: return "NS2 Bridge can't find this game's program. Was the game moved or deleted?"
            case .noBundledSDL: return "The game's program doesn't load libSDL2 or libSDL3 from its Contents/Frameworks folder, so there's nothing to attach the helper to."
            case .noHeaderSpace: return "The game's SDL library has no room for another load entry."
            case .permission(let p): return "macOS didn't allow NS2 Bridge to change the game (\(p)). Allow NS2 Bridge under System Settings → Privacy & Security → App Management, then try again."
            case .failed(let s): return s
            }
        }
    }

    public struct Manifest: Codable, Sendable {
        public var appPath: String
        public var sdlRelativePath: String       // relative to the .app
        public var resignedApp: Bool             // main executable + seal were re-signed (and backed up)
        public var installed: Date
    }

    // MARK: Locations

    public static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NS2Bridge", isDirectory: true)
    }
    // A game's bundle ID can be empty (CMake's default) or hold a path: it must stay one name inside our folders.
    public static func settingsURL(bundleID: String) -> URL {
        supportDir.appendingPathComponent("games", isDirectory: true)
            .appendingPathComponent("\(bundleID.replacingOccurrences(of: "/", with: ":")).env")
    }
    static func backupDir(bundleID: String) -> URL {
        let name = bundleID.replacingOccurrences(of: "/", with: ":"), fm = FileManager.default
        let backups = supportDir.appendingPathComponent("Backups", isDirectory: true)
        let dir = backups.appendingPathComponent(name.isEmpty || name.hasPrefix(".") ? "_" + name : name, isDirectory: true)
        if bundleID.isEmpty, !fm.fileExists(atPath: dir.path), fm.fileExists(atPath: backups.appendingPathComponent("manifest.json").path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)      // 1.0.0 put these files straight into Backups
            for f in (try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? [] where !f.hasDirectoryPath {
                try? fm.moveItem(at: f, to: dir.appendingPathComponent(f.lastPathComponent))
            }
        }
        return dir
    }

    /// Every game with a backup, from the manifests: also games taken off the list.
    public static var backedUpGames: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: supportDir.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)) ?? []
        return all.compactMap { try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: $0.appendingPathComponent("manifest.json"))) }
            .map { URL(fileURLWithPath: $0.appPath) }
    }

    // MARK: Inspection

    /// ID ("" if it has none) and program, read now: `Bundle` keeps what it saw first at a path until NS2 Bridge quits.
    public static func info(_ app: URL) -> (id: String, program: URL)? {
        guard let d = CFBundleCopyInfoDictionaryForURL(app as CFURL) as? [String: Any] else { return nil }
        let program = app.appendingPathComponent("Contents/MacOS/" + (d["CFBundleExecutable"] as? String ?? app.deletingPathExtension().lastPathComponent))
        return FileManager.default.fileExists(atPath: program.path) ? (d["CFBundleIdentifier"] as? String ?? "", program) : nil
    }

    /// The SDL library bundled inside the app that the main executable loads.
    public static func bundledSDL(in app: URL) -> URL? {
        guard let exe = info(app)?.program, let deps = try? MachOPatcher.loadedDylibs(exe) else { return nil }
        let frameworks = app.appendingPathComponent("Contents/Frameworks")
        for dep in deps where dep.contains("libSDL2") || dep.contains("libSDL3") {
            let name = (dep as NSString).lastPathComponent
            let candidate = frameworks.appendingPathComponent(name).resolvingSymlinksInPath()      // never a library shared with others
            if FileManager.default.fileExists(atPath: candidate.path), candidate.path.hasPrefix(app.resolvingSymlinksInPath().path + "/") { return candidate }
        }
        return nil
    }

    public static func isInstalled(_ app: URL) -> Bool {
        guard let sdl = bundledSDL(in: app) else { return false }
        let helper = sdl.deletingLastPathComponent().appendingPathComponent(helperName)
        return FileManager.default.fileExists(atPath: helper.path)
            && isPatched(sdl)
    }

    /// Why the helper can't be installed, or nil if it can.
    static func blocker(_ app: URL) -> InstallError? {
        guard let sdl = bundledSDL(in: app) else { return .noBundledSDL }
        return MachOPatcher.canAddWeakDylib(loadPath, to: sdl) ? nil : .noHeaderSpace
    }

    static func isPatched(_ sdl: URL) -> Bool { (try? MachOPatcher.loadedDylibs(sdl).contains(loadPath)) ?? false }

    static func manifest(_ bundleID: String) -> Manifest? {
        let url = backupDir(bundleID: bundleID).appendingPathComponent("manifest.json")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
    }

    // MARK: Install / uninstall

    /// `settings` become KEY=VALUE lines the helper applies at game start-up.
    public static func install(_ app: URL, helper: URL, settings: [String: String],
                               hardened: Bool, libraryValidationDisabled: Bool) throws {
        guard let (bid, exe) = info(app) else { throw InstallError.notAnApp }
        if let why = blocker(app) { throw why }
        guard let sdl = bundledSDL(in: app) else { throw InstallError.noBundledSDL }
        let fm = FileManager.default
        let backup = backupDir(bundleID: bid)
        let resignApp = hardened && !libraryValidationDisabled    // see type comment
        let sdlRel = String(sdl.path.dropFirst(app.resolvingSymlinksInPath().path.count + 1))

        // A download macOS hasn't checked yet would be "damaged" once changed. Bit 0x40: it was opened and approved.
        var mark = [UInt8](repeating: 0, count: 512)
        if getxattr(app.path, "com.apple.quarantine", &mark, mark.count, 0, 0) > 4,
           let flags = UInt16(String(decoding: mark.prefix(4), as: UTF8.self), radix: 16), flags & 0x40 == 0 {
            throw InstallError.failed("macOS hasn't checked this download yet. Open the game once and quit it, then install the helper.")
        }

        if resignApp, isInstalled(app) { try uninstall(app) }      // an update put the game's own program back: start over with it
        try writeSettings(settings, bundleID: bid)
        if isInstalled(app) {                                      // settings refreshed; update an outdated helper
            if helperNeedsUpdate(app, helper: helper) { try refreshHelper(app, helper: helper) }
            return
        }

        // 1. Back up originals. A library without our load entry is the game's own: a backup already there is from
        //    an older version of the game, or belongs to another app with the same bundle ID.
        //    shortcut: one backup per bundle ID, so a copy that was renamed meanwhile loses its own; a folder per copy if that matters.
        if !isPatched(sdl) {
            if let first = manifest(bid)?.appPath, first != app.path {
                if isInstalled(URL(fileURLWithPath: first)) {
                    throw InstallError.failed("The helper is already in \(first), which has the same bundle ID. Remove it there first.")
                }
                let disk = first.split(separator: "/").prefix(2).joined(separator: "/")
                if disk.hasPrefix("Volumes/"), !fm.fileExists(atPath: "/" + disk) {
                    throw InstallError.failed("The helper is also in \(first), on a disk that isn't connected. Connect it and remove the helper there first. If that copy is gone for good, delete \(backup.path).")
                }
            }
            try? fm.removeItem(at: backup)
            try fm.createDirectory(at: backup, withIntermediateDirectories: true)
            try copyReplacing(sdl, to: backup.appendingPathComponent(sdl.lastPathComponent))
            if resignApp {
                try copyReplacing(exe, to: backup.appendingPathComponent("executable"))
                let seal = app.appendingPathComponent("Contents/_CodeSignature/CodeResources")
                if fm.fileExists(atPath: seal.path) { try copyReplacing(seal, to: backup.appendingPathComponent("CodeResources")) }
            }
            let m = Manifest(appPath: app.path, sdlRelativePath: sdlRel, resignedApp: resignApp, installed: Date())
            try JSONEncoder().encode(m).write(to: backup.appendingPathComponent("manifest.json"))
        }

        do {
            // 2. Helper next to the SDL library.
            let helperDest = sdl.deletingLastPathComponent().appendingPathComponent(helperName)
            try atomicReplace(helperDest) { tmp in
                try fm.copyItem(at: helper, to: tmp)
                try sign(tmp)
            }
            // 3. SDL library: add the weak load command, re-sign (new file, swapped in atomically).
            try atomicReplace(sdl) { tmp in
                try fm.copyItem(at: sdl, to: tmp)
                try MachOPatcher.addWeakDylib(loadPath, to: tmp)
                try sign(tmp)
            }
            // 4. Re-sign the app only when macOS would reject the modified library otherwise.
            if resignApp { try signApp(app) }
        } catch {
            try? uninstall(app)                                    // never leave a game half changed
            throw classify(error)
        }
    }

    /// The helper's version marker ("NS2RUMBLE_VERSION=<n>", a string constant in ns2rumble.c).
    /// Signatures differ per copy, so the marker, not the bytes, says whether a copy is current.
    public static func helperVersion(_ file: URL) -> Int {
        guard let d = try? Data(contentsOf: file, options: .mappedIfSafe),
              let r = d.range(of: Data("NS2RUMBLE_VERSION=".utf8)) else { return 0 }
        let digits = d[r.upperBound...].prefix(6).prefix { (0x30...0x39).contains($0) }
        return Int(String(decoding: digits, as: UTF8.self)) ?? 0
    }

    /// The copy inside the game is older than the one in NS2 Bridge.
    public static func helperNeedsUpdate(_ app: URL, helper: URL) -> Bool {
        guard isInstalled(app), let sdl = bundledSDL(in: app) else { return false }
        let installed = sdl.deletingLastPathComponent().appendingPathComponent(helperName)
        return helperVersion(installed) < helperVersion(helper)
    }

    /// Swap in the current helper (new file, then rename).
    public static func refreshHelper(_ app: URL, helper: URL) throws {
        guard let sdl = bundledSDL(in: app) else { throw InstallError.noBundledSDL }
        let fm = FileManager.default
        let dest = sdl.deletingLastPathComponent().appendingPathComponent(helperName)
        do {
            try atomicReplace(dest) { tmp in
                try fm.copyItem(at: helper, to: tmp)
                try sign(tmp)
            }
        } catch {
            throw classify(error)
        }
    }

    public static func uninstall(_ app: URL) throws {
        guard let (bid, exe) = info(app) else { throw InstallError.notAnApp }
        let fm = FileManager.default
        let backup = backupDir(bundleID: bid)
        let m = manifest(bid), sdl = app.appendingPathComponent(m?.sdlRelativePath ?? "")
        let originalSDL = backup.appendingPathComponent(sdl.lastPathComponent)
        guard let m, MachOPatcher.uuid(sdl) == MachOPatcher.uuid(originalSDL) else {     // a backup of this build of the game
            throw InstallError.failed("No backup found for this version of the game, so it can't be restored automatically. Reinstalling the game restores it.")
        }
        func putBack(_ saved: URL, _ file: URL) throws {           // an unchanged file stays as it is: writing it could fail
            if !fm.contentsEqual(atPath: file.path, andPath: saved.path) { try atomicReplace(file) { tmp in try fm.copyItem(at: saved, to: tmp) } }
        }
        do {                                                       // the library last: until then the game counts as installed
            let savedExe = backup.appendingPathComponent("executable")
            if m.resignedApp, MachOPatcher.uuid(exe) == MachOPatcher.uuid(savedExe) {    // else an update replaced it: keep that
                try putBack(savedExe, exe)
                let seal = app.appendingPathComponent("Contents/_CodeSignature/CodeResources")
                let savedSeal = backup.appendingPathComponent("CodeResources")
                if fm.fileExists(atPath: savedSeal.path) { try putBack(savedSeal, seal) }
            }
            try putBack(originalSDL, sdl)
            try? fm.removeItem(at: sdl.deletingLastPathComponent().appendingPathComponent(helperName))
        } catch {
            throw classify(error)
        }
        if m.appPath != app.path, isInstalled(URL(fileURLWithPath: m.appPath)) { return }      // this was a copy: the first one still needs them
        try? fm.removeItem(at: settingsURL(bundleID: bid))
        try? fm.removeItem(at: backup)
    }

    /// Rewrite a game's settings file (e.g. after the button layout or Xbox mode changes).
    public static func writeSettings(_ settings: [String: String], bundleID: String) throws {
        let url = settingsURL(bundleID: bundleID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let body = settings.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.replacingOccurrences(of: "\n", with: "\\n"))" }
            .joined(separator: "\n")
        try ("# Written by NS2 Bridge. Applied by its helper when the game starts.\n" + body + "\n")
            .write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: Helpers

    /// Build the new file next to the target, then swap it in: a signed binary is never rewritten in place.
    static func atomicReplace(_ target: URL, build: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".ns2-\(UUID().uuidString)-" + target.lastPathComponent)
        defer { try? fm.removeItem(at: tmp) }
        try build(tmp)
        guard rename(tmp.path, target.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }      // read-only files too
    }

    static func copyReplacing(_ src: URL, to dst: URL) throws {
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.copyItem(at: src, to: dst)
    }

    static func sign(_ file: URL) throws {
        let r = GameAnalyzer.runStatus("/usr/bin/codesign", ["--force", "--sign", "-", file.path])
        guard r.status == 0 else { throw InstallError.failed("codesign failed: \(r.output)") }
    }

    /// Ad-hoc re-sign of the app (main executable + seal), keeping its entitlements, without the
    /// hardened runtime. Nested code keeps its own signatures.
    static func signApp(_ app: URL) throws {
        let r = GameAnalyzer.runStatus("/usr/bin/codesign", ["--force", "--sign", "-", "--preserve-metadata=entitlements", app.path])
        guard r.status == 0 else { throw InstallError.failed("codesign failed: \(r.output)") }
    }

    static func classify(_ error: Error) -> InstallError {
        if let e = error as? InstallError { return e }
        var cause = error as NSError                               // the last one in the chain has the real reason
        while let e = cause.underlyingErrors.first { cause = e as NSError }
        switch cause.domain == NSPOSIXErrorDomain ? Int32(cause.code) : 0 {
        case EPERM: return .permission(error.localizedDescription)
        case EACCES: return .failed("This account isn't allowed to change the game. Ask an administrator to do it, or copy the game to the Applications folder in your home folder and add that copy.")
        case EROFS: return .failed("The game is on a disk that can't be changed. Copy it to Applications first, then add that copy.")
        default: return .failed(error.localizedDescription)
        }
    }
}
