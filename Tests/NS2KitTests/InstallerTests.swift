import XCTest
@testable import NS2Kit

final class InstallerTests: XCTestCase {
    /// A temporary folder that is also the home folder, so backups go in there.
    private func temporaryHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ns2-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let before = getenv("CFFIXED_USER_HOME").map { String(cString: $0) }
        setenv("CFFIXED_USER_HOME", dir.path, 1)
        addTeardownBlock {
            if let before { setenv("CFFIXED_USER_HOME", before, 1) } else { unsetenv("CFFIXED_USER_HOME") }
            try? FileManager.default.removeItem(at: dir)
        }
        guard GameInstaller.supportDir.path.contains(dir.lastPathComponent) else { throw XCTSkip("would use the real backups") }
        return dir
    }

    /// A real little game in a temporary folder: Remove and a failed install must leave the files the game had.
    func testInstallerLeavesTheGameAsItWas() throws {
        let dir = try temporaryHome()
        let app = dir.appendingPathComponent("Game.app"), sdl = "Frameworks/libSDL2-2.0.0.dylib"
        func sh(_ script: String) { XCTAssertEqual(GameAnalyzer.runStatus("/bin/sh", ["-ec", "cd '\(dir.path)'; " + script]).status, 0) }
        func build(_ version: Int, _ pad: String = "-Wl,-headerpad,0x200") {
            sh("""
            rm -rf Game.app; mkdir -p Game.app/Contents/MacOS Game.app/Contents/Frameworks; cd Game.app/Contents
            echo '<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Game</string><key>CFBundleIdentifier</key><string>a.b</string></dict></plist>' > Info.plist
            echo 'int SDL_JoystickRumble(void){return \(version);}' | clang -xc - -dynamiclib \(pad) -install_name @rpath/libSDL2-2.0.0.dylib -o \(sdl)
            echo 'int SDL_JoystickRumble(void); int main(void){return SDL_JoystickRumble()-\(version);}' | clang \(sdl) -xc - -o MacOS/Game
            codesign -s - -o runtime ../../Game.app
            """)
        }
        func files() -> [Data?] {
            ["MacOS/Game", sdl, "_CodeSignature/CodeResources", "Frameworks/ns2rumble.dylib"].map { try? Data(contentsOf: app.appendingPathComponent("Contents/" + $0)) }
        }
        func install() throws {
            let a = GameAnalyzer.analyze(app)
            try GameInstaller.install(app, helper: dir.appendingPathComponent("h.dylib"), settings: [:], hardened: a.hardenedRuntime, libraryValidationDisabled: a.libraryValidationDisabled)
        }
        sh("echo 'int h;' | clang -xc - -dynamiclib -o h.dylib")
        build(1); XCTAssertEqual(GameAnalyzer.analyze(app).verdict, .needsInstall)
        try install()
        build(2); let v2 = files()                                                  // the game updates itself
        XCTAssertThrowsError(try GameInstaller.uninstall(app), "the backup is version 1's")
        XCTAssertEqual(files(), v2)
        try install(); try GameInstaller.uninstall(app)
        XCTAssertEqual(files(), v2, "Remove puts back version 2, not the backup of version 1")
        sh("xattr -wx com.apple.FinderInfo 0000000000000000000C\(String(repeating: "0", count: 44)) Game.app")
        XCTAssertThrowsError(try install(), "codesign refuses a game with a Finder tag")
        XCTAssertEqual(files(), v2); XCTAssertFalse(GameInstaller.isInstalled(app))
        build(3, ""); let v3 = files()
        XCTAssertEqual(GameAnalyzer.analyze(app).verdict, .cantInstall)
        XCTAssertThrowsError(try install(), "no room for the load entry")
        XCTAssertEqual(files(), v3)

        build(4); let v4 = files()
        sh("xattr -w com.apple.quarantine '0083;00000000;Browser;' Game.app")
        XCTAssertThrowsError(try install(), "a download that was never opened")
        XCTAssertEqual(files(), v4)
        sh("xattr -w com.apple.quarantine '01c3;00000000;Browser;' Game.app")       // opened and approved
        try install()
        XCTAssertEqual(GameInstaller.backedUpGames.map(\.path), [app.path])
        sh("chmod 555 Game.app/Contents/MacOS")
        XCTAssertThrowsError(try GameInstaller.uninstall(app)) { XCTAssertTrue("\($0)".contains("administrator"), "\($0)") }
        XCTAssertTrue(GameInstaller.isInstalled(app), "Remove can be tried again")
        sh("chmod 755 Game.app/Contents/MacOS; cp -R Game.app Copy.app")
        try GameInstaller.uninstall(dir.appendingPathComponent("Copy.app"))         // the backup is still the first one's
        try GameInstaller.uninstall(app)
        XCTAssertEqual(files(), v4)
        XCTAssertEqual(GameInstaller.backedUpGames, [])

        sh("chmod 555 Game.app/Contents/MacOS")                                     // codesign can't change the program, and it can't be put back
        XCTAssertThrowsError(try install())
        XCTAssertEqual(files(), v4); XCTAssertFalse(GameInstaller.isInstalled(app))
        sh("chmod 755 Game.app/Contents/MacOS; chmod 444 Game.app/Contents/\(sdl); cp -R Game.app Original.app")
        try install()
        sh("for f in MacOS/Game _CodeSignature/CodeResources; do cp Original.app/Contents/$f Game.app/Contents/$f; done")      // an update that leaves the library alone
        XCTAssertTrue(GameInstaller.isInstalled(app) && GameAnalyzer.analyze(app).hardenedRuntime, "macOS doesn't start this mix")
        try install()
        XCTAssertFalse(GameAnalyzer.analyze(app).hardenedRuntime)
        try GameInstaller.uninstall(app)
        XCTAssertEqual(files(), v4)

        try install()                                                               // the only backup of a game on a disk that isn't connected
        let manifest = GameInstaller.backupDir(bundleID: "a.b").appendingPathComponent("manifest.json")
        try String(contentsOf: manifest, encoding: .utf8).replacingOccurrences(of: #""appPath":"[^"]*""#, with: #""appPath":"/Volumes/Not here/Game.app""#, options: .regularExpression)
            .write(to: manifest, atomically: true, encoding: .utf8)
        XCTAssertEqual(GameInstaller.backedUpGames.map(\.path), ["/Volumes/Not here/Game.app"])
        build(5)
        XCTAssertThrowsError(try install()) { XCTAssertTrue("\($0)".contains("isn't connected"), "\($0)") }
        XCTAssertEqual(GameInstaller.backedUpGames.map(\.path), ["/Volumes/Not here/Game.app"])

        sh("sed -i '' s/a.b/c.d/ Game.app/Contents/Info.plist")
        XCTAssertEqual(GameInstaller.info(app)?.id, "c.d", "read again, not remembered")
    }

    /// The game names its backup folder: it must stay one folder of its own.
    func testBundleIDsStayInsideTheFolders() throws {
        let backups = try temporaryHome().appendingPathComponent("Library/Application Support/NS2Bridge/Backups")
        try FileManager.default.createDirectory(at: backups.appendingPathComponent("other.game"), withIntermediateDirectories: true)
        for f in ["manifest.json", "libSDL2.dylib", "other.game/manifest.json"] { try Data(f.utf8).write(to: backups.appendingPathComponent(f)) }
        for f in ["manifest.json", "libSDL2.dylib"] {                               // 1.0.0 kept those of a game without an ID outside a folder
            XCTAssertEqual(try? Data(contentsOf: GameInstaller.backupDir(bundleID: "").appendingPathComponent(f)), Data(f.utf8))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).sorted(), ["_", "other.game"])
        for id in ["", ".", "..", "../../name", "/etc"] {
            XCTAssertEqual(GameInstaller.backupDir(bundleID: id).standardizedFileURL.deletingLastPathComponent().lastPathComponent, "Backups", id)
            XCTAssertEqual(GameInstaller.settingsURL(bundleID: id).standardizedFileURL.deletingLastPathComponent().lastPathComponent, "games", id)
        }
        XCTAssertEqual(GameInstaller.backupDir(bundleID: "com.example.game").lastPathComponent, "com.example.game")
    }

    /// A game that is still being copied: every cut and every damaged header is read without a crash.
    func testDamagedFilesAreReadSafely() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ns2-cut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("lib")
        XCTAssertEqual(GameAnalyzer.runStatus("/bin/sh", ["-ec", "echo 'int f(void){return 1;}' | clang -xc - -dynamiclib -arch arm64 -arch x86_64 -o '\(f.path)'"]).status, 0)
        let whole = try Data(contentsOf: f)
        XCTAssertTrue(MachOPatcher.symbols(f).contains { $0.name == "_f" && !$0.undefined })
        let parts = try MachOPatcher.sliceOffsets([UInt8](whole))                   // one for each chip type
        for n in Array(stride(from: 0, to: parts[0], by: 61)) + parts.flatMap({ stride(from: $0, to: $0 + 1200, by: 16) }) + [20000, whole.count - 1] {
            var cut = whole.prefix(n)
            for broken in [false, true] {
                if broken, n > 64 { for i in 4..<64 { cut[i] = 0xFF } }
                try cut.write(to: f)
                _ = MachOPatcher.symbols(f); _ = MachOPatcher.uuid(f); _ = try? MachOPatcher.loadedDylibs(f)
                _ = MachOPatcher.canAddWeakDylib("@loader_path/x.dylib", to: f)
            }
        }
        var damaged = whole; for p in parts { damaged.replaceSubrange(p + 16..<p + 20, with: [255, 255, 255, 255]) }
        try damaged.write(to: f)
        XCTAssertFalse(MachOPatcher.canAddWeakDylib("@loader_path/x.dylib", to: f), "the number of load commands can't be right")

        var old = whole; old.replaceSubrange(parts[0]..<parts[0] + 4, with: [0xCE, 0xFA, 0xED, 0xFE])      // a game with a 32-bit part first,
        old.replaceSubrange(parts[1] + 4..<parts[1] + 8, with: [7, 0, 0, 1]); try old.write(to: f)          // then an Intel one: that one runs
        XCTAssertTrue(MachOPatcher.symbols(f).contains { $0.name == "_f" })
    }
}
