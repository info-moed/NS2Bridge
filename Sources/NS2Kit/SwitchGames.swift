import Foundation

/// Switch games packed as Mac apps by nxnative's packer (NX2Apple and nxnative build them): each runs nxnative's
/// engine (`Contents/MacOS/dmhost`) and names its game in Info.plist (`DMTitleID`). NS2 Bridge's controllers reach
/// the game through its helper, which the app's launcher loads from the game's own settings file:
/// `~/Library/Application Support/nxnative/<title ID>/env.txt` (KEY=VALUE lines, applied to the engine's
/// environment; the first line that sets a variable wins). NS2 Bridge only ever edits its own marked block in it,
/// so the player's lines stay as they are, and nothing in the signed app changes.
public enum SwitchGames {
    public static let blockStart = "# >>> NS2 Bridge: its controllers in this game (switch it off in the Games tab)"
    public static let blockEnd = "# <<< NS2 Bridge"

    /// The game's title ID if `app` is a Switch game app (Info.plist `DMTitleID` and the engine inside).
    public static func titleID(of app: URL) -> String? {
        let info = app.appendingPathComponent("Contents/Info.plist")
        guard let d = NSDictionary(contentsOf: info), let id = d["DMTitleID"] as? String,
              !id.isEmpty, !id.contains("/"),
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/dmhost").path)
        else { return nil }
        return id
    }

    /// The game's name as its app gives it (`CFBundleName`), else the app's file name.
    public static func title(of app: URL) -> String {
        let d = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        return (d?["CFBundleName"] as? String) ?? app.deletingPathExtension().lastPathComponent
    }

    public static func settingsFile(titleID: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/nxnative/\(titleID)/env.txt")
    }

    /// Switch game apps directly inside these folders (and one level of subfolders, for a "Switch Games" folder).
    public static func discover(in folders: [URL]) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        func scan(_ dir: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            for u in items {
                if u.pathExtension == "app" { if titleID(of: u) != nil { found.append(u) } }
                else if depth > 0, (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { scan(u, depth: depth - 1) }
            }
        }
        for f in folders { scan(f, depth: 1) }
        return found.sorted { $0.path < $1.path }
    }

    // MARK: The settings file

    /// `text` with NS2 Bridge's block set to load `helperPath` (nil: the block removed). The block goes first,
    /// because the first line that sets a variable wins; a `DYLD_INSERT_LIBRARIES` of the player's own is kept
    /// below it and its libraries are loaded too.
    public static func updated(_ text: String, helperPath: String?) -> String {
        var lines = text.components(separatedBy: "\n")
        lines.removeAll {                                                  // also a block an editor changed
            let l = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return l.hasPrefix("# >>> NS2 Bridge") || l.hasPrefix("# <<< NS2 Bridge")
                || l.hasPrefix("DYLD_INSERT_LIBRARIES=/") && l.split(separator: ":")[0].hasSuffix("/ns2rumble.dylib")
        }
        while lines.first == "" && lines.count > 1 { lines.removeFirst() }
        var rest = lines.joined(separator: "\n")
        if rest.isEmpty || rest == "\n" { rest = "" }
        guard let helperPath else { return rest }
        var libraries = [helperPath]
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.hasPrefix("DYLD_INSERT_LIBRARIES"), let eq = t.firstIndex(of: "=") else { continue }
            let key = t[..<eq].trimmingCharacters(in: .whitespaces)
            guard key == "DYLD_INSERT_LIBRARIES" else { continue }
            libraries += t[t.index(after: eq)...].split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasSuffix("/ns2rumble.dylib") }
            break
        }
        let block = [blockStart, "DYLD_INSERT_LIBRARIES=" + libraries.joined(separator: ":"), blockEnd].joined(separator: "\n")
        return rest.isEmpty ? block + "\n" : block + "\n" + rest
    }

    /// The helper path NS2 Bridge's block in `text` loads, if there is a block.
    public static func helperPath(in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let s = lines.firstIndex(of: blockStart) else { return nil }
        for l in lines[s...] {
            if l == blockEnd { break }
            if l.hasPrefix("DYLD_INSERT_LIBRARIES=") {
                return l.dropFirst("DYLD_INSERT_LIBRARIES=".count).split(separator: ":").first.map(String.init)
            }
        }
        return nil
    }

    public static func isEnabled(titleID: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        (try? String(contentsOf: settingsFile(titleID: titleID, home: home), encoding: .utf8)).flatMap(helperPath(in:)) != nil
    }

    /// Turn NS2 Bridge's controllers on (`helper` given) or off for a game. Writes only when something changes;
    /// removes the file again if NS2 Bridge's block was all it held.
    public static func set(titleID: String, helper: URL?, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let fm = FileManager.default
        let file = settingsFile(titleID: titleID, home: home)
        let link = (try? fm.destinationOfSymbolicLink(atPath: file.path)) != nil      // the player's own: it stays, what it points to changes
        let old = link || fm.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""      // unreadable: never overwrite it
        // The block loads a copy kept beside it: macOS kills a game whose inserted library is gone (NS2 Bridge deleted, moved).
        let copy = file.deletingLastPathComponent().appendingPathComponent(GameInstaller.helperName)
        if let helper, !fm.contentsEqual(atPath: helper.path, andPath: copy.path) {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contentsOf: helper).write(to: copy, options: .atomic)
        }
        let new = updated(old, helperPath: helper == nil ? nil : copy.path)
        if new != old {
            if new.isEmpty, !link { try fm.removeItem(at: file) }
            else { try new.write(to: file.resolvingSymlinksInPath(), atomically: true, encoding: .utf8) }
        }
        if !new.contains(GameInstaller.helperName) { try? fm.removeItem(at: copy) }      // never while a line still names it
    }
}
