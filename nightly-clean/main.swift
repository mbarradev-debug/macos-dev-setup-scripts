// Mac Nightly Clean: nightly cleanup for macOS and the Macade app.
// Author: Miguel Barra
//
// All the cleanup logic lives in this one binary on purpose. It is the program
// that holds Full Disk Access, so it never runs editable scripts or tools that
// other programs could replace (brew, npm, docker). It only calls lsof, ps,
// curl and bsdtar from macOS itself.
//
// Safety model:
//   - Only locations listed explicitly below are cleaned.
//   - The protected list always wins over the cleanup list.
//   - Every folder is opened without following symlinks, component by component.
//   - Never uses sudo. A failing step is logged and the rest continues.

import Foundation

// MARK: - Settings

let bundleID = "com.mbarra.mac-nightly-clean"
let macadeID = "com.macade.app"
let day: TimeInterval = 86_400
let dockerMinAgeDays = 7.0
let tempMinAgeDays = 3.0
let orphanMinAgeDays = 7.0
let partialDownloadMaxAgeDays = 7.0
let recentDownloadSeconds: TimeInterval = 600

/// Never deleted, nor anything inside them (relative to home, case-insensitive).
let protectedPaths = [
    "Documents", "Desktop", "Pictures", "Movies", "Music", "Workspace",
    "ROMs", "RetroArch-Library", "Applications",
    ".ssh", ".gnupg", ".config", ".docker", ".mame", ".local/bin", ".local/share/claude",
    ".zshrc", ".zprofile", ".zshenv", ".zsh_history", ".gitconfig", ".npmrc", ".tmux.conf",
    ".claude.json", ".claude/settings.json", ".claude/settings.local.json", ".claude/CLAUDE.md",
    ".claude/skills", ".claude/agents", ".claude/commands", ".claude/plugins", ".claude/hooks",
    ".claude/output-styles", ".claude/keybindings.json", ".claude/.credentials.json",
    "Library/Mobile Documents", "Library/CloudStorage", "Library/Mail", "Library/Messages",
    "Library/Photos", "Library/Calendars", "Library/Keychains", "Library/Preferences",
    "Library/HTTPStorages", "Library/Cookies", "Library/Containers", "Library/Group Containers",
    "Library/Safari", "Library/WebKit",
    "Library/Application Support/RetroArch", "Library/Application Support/mame",
    "Library/Application Support/fbneo", "Library/Application Support/Macade/FightcadeRuntime",
    "Library/Application Support/Claude", "Library/Application Support/AddressBook",
    "Library/Application Support/Docker Desktop",
    "Library/Logs/Claude", "Library/Caches/JetBrains", "Library/Caches/CloudKit",
]
/// Same, for every name in ~/Library/Caches that starts with one of these.
let protectedCachePrefixes = ["com.apple.", "com.anthropic.", "claude desktop"]

/// Known app caches: folder in ~/Library/Caches and the app that must be closed.
let cacheTargets: [(dir: String, app: String?)] = [
    ("Homebrew", "tool:homebrew"), ("pnpm", "tool:npm"), ("node-gyp", "tool:npm"),
    ("Google/Chrome", "com.google.Chrome"), ("com.google.GoogleUpdater", nil),
    ("Firefox", "org.mozilla.firefox"), ("Mozilla", "org.mozilla.firefox"),
    ("com.googlecode.iterm2", "com.googlecode.iterm2"),
    ("com.microsoft.VSCode", "com.microsoft.VSCode"), ("com.microsoft.VSCode.ShipIt", "com.microsoft.VSCode"),
    ("org.jkiss.dbeaver.core.product", "org.jkiss.dbeaver.core.product"),
    ("notion.id", "notion.id"), ("notion.id.ShipIt", "notion.id"),
    ("com.linear", "com.linear"), ("com.linear.ShipIt", "com.linear"),
    ("com.postmanlabs.mac", "com.postmanlabs.mac"), ("com.postmanlabs.mac.ShipIt", "com.postmanlabs.mac"),
    ("md.obsidian", "md.obsidian"), ("md.obsidian.ShipIt", "md.obsidian"),
    ("us.zoom.xos", "us.zoom.xos"), ("org.videolan.vlc", "org.videolan.vlc"),
    ("org.cogx.cog", "org.cogx.cog"), ("com.aone.keka", "com.aone.keka"),
    ("com.hegenberg.KeyboardCleanTool", "com.hegenberg.KeyboardCleanTool"),
]
let logFolders = ["Homebrew", "Notion", "Linear", "JetBrains", "zoom.us", "CoreSimulator"]
let crashExtensions: Set<String> = ["ips", "crash", "diag", "spin", "hang", "panic"]
let claudeHistoryFolders = ["todos", "shell-snapshots", "statsig", "debug", "file-history",
                            "session-env", "paste-cache", "telemetry", "plans"]

/// Disc images, console ROMs and saves: always kept in Downloads, with the whole folder that holds them.
/// Installers (.dmg, .pkg) are not here on purpose.
let gameExtensions: Set<String> = [
    // Disc images (PS1, Saturn, Dreamcast, PS2, PSP, GameCube, Wii...)
    "iso", "bin", "cue", "img", "ccd", "sub", "mdf", "mds", "chd", "pbp", "ecm", "m3u", "cso", "zso", "ciso", "gdi", "cdi",
    "nrg", "toc", "gcm", "gcz", "rvz", "wia", "wbfs", "wad", "wud", "wux",
    // Cartridges
    "nes", "fds", "unf", "unif", "sfc", "smc", "swc", "gb", "gbc", "gba", "nds", "dsi", "3ds", "cia", "cci", "nsp", "nsz",
    "xci", "xcz", "n64", "z64", "v64", "ndd", "vb", "smd", "gen", "32x", "sms", "gg", "sg", "pce", "sgx", "a26", "a52", "a78",
    "j64", "jag", "lnx", "ngp", "ngc", "ws", "wsc", "neo", "rom", "vpk", "d64", "t64", "adf", "dsk",
    // Saves
    "srm", "sav", "state", "fs", "eep", "sra", "mcr", "mcd", "gci",
]
/// Mega Drive ROMs may use .md, like Markdown. They are never this small, and notes are rarely this big.
let megaDriveMinBytes: off_t = 65_536
/// Archives are deleted only when their content is clearly ordinary (see romReason).
let archiveExtensions: Set<String> = ["zip", "7z", "rar", "tar", "tgz", "gz", "tbz", "bz2", "txz", "xz", "zst"]
/// Extensions that ROM chips do not use. Ambiguous ones (.bin, .rom, .md, .key, .dat, .c, .1a...) are left out.
let ordinaryExtensions: Set<String> = [
    "txt", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "tsv", "rtf", "odt", "ods", "odp", "epub", "pages",
    "numbers", "jpg", "jpeg", "png", "gif", "webp", "heic", "svg", "bmp", "tiff", "ico", "icns", "psd", "ai", "fig", "sketch",
    "mp3", "m4a", "flac", "ogg", "mp4", "mov", "mkv", "avi", "webm", "srt", "vtt", "ttf", "otf", "woff", "woff2",
    "html", "htm", "css", "scss", "sass", "less", "js", "jsx", "mjs", "cjs", "ts", "tsx", "vue", "svelte", "astro", "json",
    "jsonc", "yml", "yaml", "toml", "xml", "ini", "conf", "lock", "mdx", "sql", "prisma", "graphql", "py", "rb", "go",
    "java", "kt", "swift", "cpp", "hpp", "rs", "php", "sh", "zsh", "bash", "bat", "ps1", "lua", "vim", "ipynb",
    "gitignore", "gitattributes", "editorconfig", "prettierrc", "eslintrc", "npmrc", "nvmrc", "dockerignore",
    "plist", "strings", "storyboard", "xib", "exe", "msi", "dll", "dmg", "pkg", "ds_store",
]
let ordinaryNames: Set<String> = ["license", "licence", "readme", "changelog", "authors", "contributing", "notice",
                                  "makefile", "dockerfile", "procfile", "gemfile"]
let gameFolders: Set<String> = ["roms", "rom", "bios", "savestates", "saves", "states"]
let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial", "opdownload", "aria2", "tmp"]

// MARK: - Command line

let arguments = Array(CommandLine.arguments.dropFirst())
let verbose = arguments.contains("--verbose")
let mode = arguments.first { $0 != "--verbose" } ?? "--help"
guard ["--run", "--dry-run", "--check-access"].contains(mode), arguments.count <= 2,
      arguments.allSatisfy({ $0 == mode || $0 == "--verbose" }) else {
    print("""
    Mac Nightly Clean
      --dry-run        Show what would be deleted and the space it would free (deletes nothing)
      --run            Clean for real (this is what the nightly job runs)
      --check-access   Check whether macOS lets this program read the Trash and Downloads
      --verbose        With --dry-run or --run: list every item
    """)
    exit(mode == "--help" || mode == "-h" ? 0 : 2)
}
let dryRun = mode != "--run"

// MARK: - Environment (never trusts environment variables in the real build)

func resolved(_ path: String) -> String? {
    guard let p = realpath(path, nil) else { return nil }
    defer { free(p) }
    return String(cString: p)
}
func die(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

let myUID = getuid()
guard myUID != 0, geteuid() == myUID else { die("Do not run this with sudo or as root.") }

#if TESTING
// The test build only works inside a throwaway home that carries a marker file.
let testEnv = ProcessInfo.processInfo.environment
guard let testHome = testEnv["NC_TEST_HOME"].flatMap(resolved),
      access(testHome + "/.nightly-clean-test-home", F_OK) == 0 else { die("Test build: no test home.") }
let home = testHome
let tempRoot: String? = resolved(home + "/../tmp")
let appFolders = [home + "/../Apps"]
let dockerSockets = [testEnv["NC_TEST_DOCKER"] ?? ""]
let clockOffset = Double(testEnv["NC_TEST_CLOCK_OFFSET"] ?? "") ?? 0
#else
let clockOffset = 0.0
guard let entry = getpwuid(myUID), let home = resolved(String(cString: entry.pointee.pw_dir)),
      home.hasPrefix("/Users/"), home.count > "/Users/".count else { die("Invalid home folder.") }
let tempRoot: String? = {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0,
          let path = resolved(String(cString: buffer)), path.hasPrefix("/private/var/folders/") else { return nil }
    return path
}()
let appFolders = ["/Applications", home + "/Applications", "/System/Applications", "/System/Library/CoreServices"]
let dockerSockets = [home + "/.docker/run/docker.sock", "/var/run/docker.sock"]
#endif

func currentTime() -> TimeInterval { Date().timeIntervalSince1970 + clockOffset }

// MARK: - Output

let logPath = home + "/Library/Logs/mac-nightly-clean.log"
var logHandle: FileHandle?
var errorCount = 0

func openLog() {
    var info = stat()
    if lstat(logPath, &info) == 0, info.st_size > 1_000_000 { rename(logPath, logPath + ".1") }
    let fd = open(logPath, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
    if fd >= 0 { logHandle = FileHandle(fileDescriptor: fd, closeOnDealloc: true) }
}
func say(_ line: String) {
    print(line)
    logHandle?.write((line + "\n").data(using: .utf8)!)
}
func fail(_ line: String) { errorCount += 1; say("  ERROR  " + line) }
func note(_ line: String) { say("  note   " + line) }
func skip(_ line: String) { say("  skip   " + line) }

func human(_ bytes: Int64) -> String {
    let b = Double(bytes)
    if b >= 1_073_741_824 { return String(format: "%.2f GB", b / 1_073_741_824) }
    if b >= 1_048_576 { return String(format: "%.1f MB", b / 1_048_576) }
    return String(format: "%.0f KB", b / 1024)
}
func short(_ path: String) -> String {
    path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

// MARK: - System facts (running programs, open files, installed apps)

func capture(_ tool: String, _ args: [String]) -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = args
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "en_US.UTF-8"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    lastExitStatus = process.terminationStatus
    return data
}
var lastExitStatus: Int32 = 0

func bundleIdentifier(_ app: String) -> String? {
    NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String
}

/// Bundle IDs of running apps, plus "tool:" entries for command line programs.
/// nil when the process list is unavailable: callers then treat everything as running.
func scanRunning() -> Set<String>? {
    #if TESTING
    return Set((testEnv["NC_TEST_RUNNING"] ?? "").split(separator: ",").map(String.init))
    #else
    var pids = [pid_t](repeating: 0, count: 16_384)
    let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    guard count > 0, let ps = capture("/bin/ps", ["-xww", "-o", "args="]), !ps.isEmpty else { return nil }
    var found = Set<String>(), seenApps = Set<String>()
    for pid in pids.prefix(Int(count)) where pid > 0 {
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
        let path = String(cString: buffer)
        // Every enclosing bundle counts: an emulator inside Macade.app means Macade is in use.
        var prefix = ""
        for part in path.split(separator: "/") {
            prefix += "/" + part
            if part.hasSuffix(".app"), seenApps.insert(prefix).inserted, let id = bundleIdentifier(prefix) { found.insert(id) }
        }
        let name = (path as NSString).lastPathComponent.lowercased()
        if ["fbneo", "snes9x", "flycast", "fightcade", "macade"].contains(where: name.contains) { found.insert(macadeID) }
        if name == "claude" && !path.contains(".app/") || path.contains("/claude/versions/") || path.contains("/claude-code/") {
            found.insert("tool:claude")
        }
        if path.contains("/Library/Homebrew/") { found.insert("tool:homebrew") }
    }
    for line in String(decoding: ps, as: UTF8.self).split(separator: "\n") {
        let first = line.split(separator: " ").first.map { ($0 as Substring).split(separator: "/").last ?? $0 } ?? ""
        if first == "claude" || line.contains("@anthropic-ai/claude-code") { found.insert("tool:claude") }
        if first == "npm" || first == "pnpm" || line.contains("npm-cli.js") || line.contains("/pnpm") { found.insert("tool:npm") }
        if line.contains("/Homebrew/brew.") { found.insert("tool:homebrew") }
    }
    return found
    #endif
}

/// Every path one of my processes has open. nil when lsof fails.
func scanOpenFiles() -> [String]? {
    guard let data = capture("/usr/sbin/lsof", ["-w", "-n", "-P", "-u", String(myUID), "-F", "n"]) else { return nil }
    let paths = String(decoding: data, as: UTF8.self).split(separator: "\n")
        .filter { $0.hasPrefix("n/") }.map { fold(String($0.dropFirst())) }
    return paths.isEmpty ? nil : Array(Set(paths)).sorted()
}
func fold(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }

struct Installed {
    var ids = Set<String>(), names = Set<String>()
    var macade = false
}
func scanInstalled() -> Installed {
    var result = Installed()
    for folder in appFolders {
        guard let items = FileManager.default.enumerator(atPath: folder) else { continue }
        for case let item as String in items {
            if items.level > 6 { items.skipDescendants(); continue }
            guard item.hasSuffix(".app") else { continue }
            if let id = bundleIdentifier(folder + "/" + item) {
                result.ids.insert(id.lowercased())
                if id == macadeID { result.macade = true }
            }
            result.names.insert(((item as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased())
        }
    }
    return result
}

// MARK: - Path rules

func isInside(_ path: String, _ parent: String) -> Bool { path == parent || path.hasPrefix(parent + "/") }

let foldedHome = fold(home)
let foldedProtected = protectedPaths.map { foldedHome + "/" + fold($0) }

/// True if the path is protected, is inside something protected, or contains something protected.
func isProtected(_ path: String) -> Bool {
    let p = fold(path)
    if foldedProtected.contains(where: { isInside(p, $0) || isInside($0, p) }) { return true }
    let caches = foldedHome + "/library/caches/"
    if p.hasPrefix(caches), protectedCachePrefixes.contains(where: p.dropFirst(caches.count).hasPrefix) { return true }
    // Claude Code's own memory notes: ~/.claude/projects/<project>/memory
    let projects = foldedHome + "/.claude/projects/"
    if p.hasPrefix(projects) {
        let parts = p.dropFirst(projects.count).split(separator: "/")
        if parts.count >= 2, parts[1] == "memory" { return true }
    }
    return false
}
func isValid(_ path: String, root: String) -> Bool {
    guard !path.isEmpty, path.hasPrefix(root + "/") else { return false }
    let parts = path.dropFirst(root.count + 1).split(separator: "/", omittingEmptySubsequences: false)
    if parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return false }
    return root != home || parts.count >= 2   // never something directly in ~
}

// MARK: - Deletion engine

enum Zone { case regenerable, userContent, trash }
enum Match { case delete, keep, unknown }
struct Tally { var bytes: Int64 = 0; var items = 0 }

var openFiles: [String] = []
var running = Set<String>()
var totals: [String: Tally] = [:]
var section = ""

/// Opens root/relative one component at a time, refusing symlinks. Caller closes it.
func openFolder(_ root: String, _ relative: String) -> Int32 {
    var fd = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    for part in relative.split(separator: "/") where fd >= 0 {
        let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        let code = errno
        close(fd)
        errno = code
        fd = next
    }
    return fd
}
func list(_ fd: Int32) -> [String]? {
    let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard copy >= 0 else { return nil }
    guard let dir = fdopendir(copy) else { close(copy); return nil }
    defer { closedir(dir) }
    var names: [String] = []
    errno = 0
    while let item = readdir(dir) {
        let name = withUnsafePointer(to: &item.pointee.d_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(item.pointee.d_namlen) + 1) { String(cString: $0) }
        }
        if name != "." && name != ".." { names.append(name) }
    }
    return errno == 0 ? names.sorted() : nil
}
func isFolder(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFDIR }
func isLink(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFLNK }
func modified(_ info: stat) -> TimeInterval { TimeInterval(info.st_mtimespec.tv_sec) }

// MARK: - Arcade ROMs inside archives

let knownRomsets = Set(romsetNames.split(whereSeparator: \.isWhitespace).map(String.init))

/// nil only when the archive is clearly not a ROM. Any doubt is a reason to keep it.
func romReason(_ path: String) -> String? {
    var name = fold(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
    // Browsers and Finder rename repeated downloads: "sf2 (1)", "sf2-2", "sf2 copy 3"
    if let suffix = name.range(of: "( ?\\([0-9]+\\)|[ -][0-9]{1,2}| (copy|copia)( [0-9]+)?)$", options: .regularExpression) {
        if knownRomsets.contains(name) { return "known MAME/FBNeo romset (\(name))" }
        name.removeSubrange(suffix)
    }
    if knownRomsets.contains(name) { return "known MAME/FBNeo romset (\(name))" }

    guard let listing = capture("/usr/bin/bsdtar", ["-tf", path]), lastExitStatus == 0 else {
        return "possible ROM: the archive could not be read"
    }
    let entries = String(decoding: listing, as: UTF8.self).split(separator: "\n").map(String.init)
        .filter { !$0.hasSuffix("/") && !$0.hasPrefix("__MACOSX/") }
    guard !entries.isEmpty else { return "possible ROM: the archive is empty" }
    for entry in entries {
        let file = (entry.lowercased() as NSString).lastPathComponent
        let ext = file.hasPrefix(".") && !file.dropFirst().contains(".") ? String(file.dropFirst()) : (file as NSString).pathExtension
        if entry.range(of: "\\.app/Contents/", options: .regularExpression) != nil { continue }
        if ordinaryExtensions.contains(ext) || ordinaryNames.contains(file) { continue }
        if ext == "md", ordinaryNames.contains((file as NSString).deletingPathExtension) { continue }
        return "possible ROM: contains \(file)"
    }
    return nil
}

struct Survey { var newest: TimeInterval = 0; var blocker: String? }

/// Read-only pass over an item before deciding: newest date and anything that forbids deleting it.
func survey(_ parent: Int32, _ name: String, _ path: String, _ zone: Zone, _ device: dev_t, into s: inout Survey) {
    if s.blocker != nil { return }
    var info = stat()
    guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return }
    s.newest = max(s.newest, modified(info))
    if isProtected(path) { s.blocker = "protected"; return }
    if info.st_uid != myUID { s.blocker = "contains files of another user"; return }
    if info.st_dev != device { s.blocker = "contains another volume"; return }
    let lower = name.lowercased()
    if zone != .trash, [".git", "node_modules", ".env"].contains(lower) || lower.hasPrefix(".env.") {
        s.blocker = "contains \(name)"; return
    }
    if zone == .userContent {
        var ext = (lower as NSString).pathExtension
        // An unfinished "game.iso.part" counts as "game.iso"
        if partialExtensions.contains(ext) { ext = ((lower as NSString).deletingPathExtension as NSString).pathExtension }
        if !isFolder(info), archiveExtensions.contains(ext), let reason = isLink(info) ? nil : romReason(path) {
            s.blocker = reason; return
        }
        let isGame = gameExtensions.contains(ext) || ext.hasPrefix("state")
            || (ext == "md" && info.st_size >= megaDriveMinBytes)
            || ext.range(of: "^[0-9]{3}$", options: .regularExpression) != nil   // split archive: game.7z.001
        if isFolder(info) ? gameFolders.contains(lower) : isGame {
            s.blocker = "looks like ROMs, disc images, BIOS or saves (\(name))"; return
        }
    }
    guard isFolder(info) else { return }
    let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { s.blocker = "cannot be read (\(String(cString: strerror(errno))))"; return }
    defer { close(fd) }
    guard let children = list(fd) else { s.blocker = "cannot be listed"; return }
    for child in children { survey(fd, child, path + "/" + child, zone, device, into: &s) }
}

/// The only place that deletes. In a dry run it only measures.
func remove(_ parent: Int32, _ name: String, _ path: String, _ device: dev_t, _ tally: inout Tally, _ problem: inout String?) -> Bool {
    var info = stat()
    guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return errno == ENOENT }
    guard !isProtected(path), info.st_uid == myUID, info.st_dev == device else { problem = problem ?? "\(short(path)): protected"; return false }
    if isFolder(info) {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0, let children = list(fd) else {
            problem = problem ?? "\(short(path)): \(String(cString: strerror(errno)))"
            if fd >= 0 { close(fd) }
            return false
        }
        var complete = true
        for child in children where !remove(fd, child, path + "/" + child, device, &tally, &problem) { complete = false }
        close(fd)
        guard complete else { return false }
    }
    if !dryRun, unlinkat(parent, name, isFolder(info) ? AT_REMOVEDIR : 0) != 0, errno != ENOENT {
        problem = problem ?? "\(short(path)): \(String(cString: strerror(errno)))"
        return false
    }
    if !isFolder(info), info.st_nlink <= 1 { tally.bytes += Int64(info.st_blocks) * 512 }
    return true
}

func add(_ tally: Tally) {
    totals[section, default: Tally()].bytes += tally.bytes
    totals[section, default: Tally()].items += tally.items
}
func report(_ label: String, _ tally: Tally) {
    guard tally.items > 0 else { return }
    let verb = dryRun ? "would delete" : "deleted"
    say("  \(verb)  \(human(tally.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(label) (\(tally.items) item\(tally.items == 1 ? "" : "s"))")
}

/// Cleans the children of one listed folder that `match` accepts. The folder itself stays.
func sweep(_ relative: String, root: String = home, zone: Zone = .regenerable, minAgeDays: Double = 0,
           app: String? = nil, match: (String, stat) -> Match = { _, _ in .delete }) {
    let folder = root + "/" + relative
    let label = relative.isEmpty ? "temporary files" : short(folder)
    let fd = openFolder(root, relative)
    guard fd >= 0 else {
        switch errno {
        case ENOENT: break
        case ELOOP, ENOTDIR: skip("\(label): it is a symlink, not followed")
        default: fail("\(label): \(String(cString: strerror(errno))) (is Full Disk Access on?)")
        }
        return
    }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, let names = list(fd) else {
        return fail("\(label): \(String(cString: strerror(errno))) (is Full Disk Access on?)")
    }
    let inUse = app.map(running.contains) ?? false
    if inUse && !dryRun { return skip("\(label): \(app!.replacingOccurrences(of: "tool:", with: "")) is open") }

    var tally = Tally(), unknown: [String] = [], busy: [String] = [], lines: [String] = []
    let now = currentTime()
    for name in names {
        var item = stat()
        guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
        switch match(name, item) {
        case .keep: continue
        case .unknown: unknown.append(name); continue
        case .delete: break
        }
        let path = folder.hasSuffix("/") ? folder + name : folder + "/" + name
        guard isValid(path, root: root), !isProtected(path) else { skip("\(short(path)): protected"); continue }
        var s = Survey()
        survey(fd, name, path, zone, info.st_dev, into: &s)
        if let blocker = s.blocker { skip("\(short(path)): \(blocker)"); continue }
        if minAgeDays > 0, now - s.newest < minAgeDays * day { continue }
        let folded = fold(path)
        if openFiles.contains(where: { isInside($0, folded) }) { busy.append(name); continue }
        var problem: String?
        var one = Tally()
        let complete = remove(fd, name, path, info.st_dev, &one, &problem)
        if complete { one.items = 1 }
        tally.bytes += one.bytes
        tally.items += one.items
        if let problem { fail(problem) }
        if verbose, complete { lines.append("           - \(name) (\(human(one.bytes)))") }
    }
    report(label + (inUse ? " [skipped tonight if still open]" : ""), tally)
    lines.forEach(say)
    add(tally)
    if !busy.isEmpty { skip("\(label): in use, kept: \(brief(busy))") }
    if !unknown.isEmpty { note("\(label): unknown, kept: \(brief(unknown))") }
}
func brief(_ names: [String]) -> String {
    names.prefix(12).joined(separator: ", ") + (names.count > 12 ? " and \(names.count - 12) more" : "")
}
func children(_ relative: String) -> [String] {
    let fd = openFolder(home, relative)
    guard fd >= 0 else { return [] }
    defer { close(fd) }
    return list(fd) ?? []
}
func isCrashReport(_ name: String) -> Bool { crashExtensions.contains((name as NSString).pathExtension.lowercased()) }

// MARK: - Macade

func cleanMacade(_ installed: Installed) {
    guard installed.macade else { return say("  Macade is not installed: nothing to do.") }
    if running.contains(macadeID) {
        if !dryRun { return skip("Macade or one of its emulators is open: skipped tonight") }
        note("Macade is open right now: a real run would skip this whole section")
    }
    sweep("Library/Logs/Macade") { name, _ in name.hasSuffix(".log") ? .delete : .unknown }
    sweep("Library/Caches/com.macade.app") { name, _ in
        ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData"].contains(name) ? .delete : .unknown
    }
    sweep("Library/Caches/Macade") { name, _ in name == "Lobby" ? .keep : .unknown }
    sweep("Library/Caches/Macade/Lobby") { name, _ in
        name.hasPrefix("channels-") && name.hasSuffix(".json") ? .delete : .unknown
    }
    sweep("Library/Logs/DiagnosticReports") { name, _ in isMacadeCrash(name) ? .delete : .keep }
    // Leftover per-match folders (named with a UUID), only when completely empty.
    let sessions = "Library/Application Support/Macade/EmbeddedEmulator"
    sweep(sessions) { name, info in
        guard UUID(uuidString: name) != nil, isFolder(info) else { return .unknown }
        let fd = openFolder(home, sessions + "/" + name)
        guard fd >= 0 else { return .unknown }
        defer { close(fd) }
        return list(fd)?.isEmpty == true ? .delete : .unknown
    }
    // Data folders are never cleaned; anything new in them is only reported.
    let known: [(String, Set<String>)] = [
        ("Library/Application Support/Macade", ["FightcadeRuntime", "EmbeddedEmulator"]),
        ("Library/Application Support/Macade/FightcadeRuntime", ["roms", "data", "savestates"]),
        ("Library/Application Support/Macade/FightcadeRuntime/data", ["fbneo", "snes9x", "flycast"]),
        ("Library/Application Support/Macade/FightcadeRuntime/data/fbneo", ["macade-gamepads-v1.txt"]),
        ("Library/Application Support/fbneo", ["config", "samples", "states", "hiscore", "eeprom", "hdd"]),
    ]
    for (folder, expected) in known {
        let extra = children(folder).filter { !expected.contains($0) && $0 != ".DS_Store" }
        if !extra.isEmpty { note("~/\(folder): unknown, kept: \(brief(extra))") }
    }
    for system in children("Library/Application Support/Macade/FightcadeRuntime/roms") {
        let partial = children("Library/Application Support/Macade/FightcadeRuntime/roms/" + system)
            .filter { partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        if !partial.isEmpty { note("possible incomplete ROM downloads, kept: \(brief(partial))") }
    }
}
func isMacadeCrash(_ name: String) -> Bool {
    isCrashReport(name) && ["Macade", "macfbneo", "snes9x", "Flycast"].contains(where: name.hasPrefix)
}

// MARK: - System

func cleanSystem(_ installed: Installed) {
    for target in cacheTargets { sweep("Library/Caches/" + target.dir, app: target.app) }

    let chrome = "Library/Application Support/Google/Chrome"
    let chromeShared: Set<String> = ["ShaderCache", "GrShaderCache", "GraphiteDawnCache", "GPUPersistentCache"]
    let chromeProfile: Set<String> = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]
    sweep(chrome, app: "com.google.Chrome") { name, _ in chromeShared.contains(name) ? .delete : .keep }
    for profile in children(chrome) where children(chrome + "/" + profile).contains("Preferences") {
        sweep(chrome + "/" + profile, app: "com.google.Chrome") { name, _ in chromeProfile.contains(name) ? .delete : .keep }
    }
    let firefox = "Library/Application Support/Firefox/Profiles"
    for profile in children(firefox) {
        sweep(firefox + "/" + profile, app: "org.mozilla.firefox") { name, _ in name == "shader-cache" ? .delete : .keep }
    }

    for folder in logFolders { sweep("Library/Logs/" + folder) }
    sweep("Library/Logs/DiagnosticReports") { name, _ in isCrashReport(name) && !isMacadeCrash(name) ? .delete : .keep }

    if let tempRoot {
        let prefixes = ["tmp.", "npm-", "homebrew-", "node-compile-cache"]
        sweep("", root: tempRoot, zone: .userContent, minAgeDays: tempMinAgeDays) { name, info in
            if name.hasPrefix("com.apple.") || info.st_uid != myUID { return .keep }
            if info.st_mode & S_IFMT == S_IFREG { return .delete }
            return isFolder(info) && prefixes.contains(where: name.hasPrefix) ? .delete : .keep
        }
    }

    sweep(".npm", app: "tool:npm") { name, _ in ["_cacache", "_logs"].contains(name) ? .delete : .keep }
    for version in children("Library/pnpm/store") {
        let store = "Library/pnpm/store/" + version
        // With a global virtual store, projects link into "links": then the store is not disposable.
        if children(store).contains("links") { note("~/\(store): projects link to it, kept"); continue }
        sweep(store, app: "tool:npm") { name, _ in ["files", "index", "index.db"].contains(name) ? .delete : .keep }
    }

    for folder in claudeHistoryFolders { sweep(".claude/" + folder, app: "tool:claude") }
    sweep(".claude", app: "tool:claude") { name, _ in name == "history.jsonl" ? .delete : .keep }
    for project in children(".claude/projects") {
        sweep(".claude/projects/" + project, app: "tool:claude") { name, _ in name == "memory" ? .keep : .delete }
    }
    sweep("Library/Caches/claude-cli-nodejs", app: "tool:claude")

    switch fullDiskAccess() {
    case .granted:
        sweep(".Trash", zone: .trash)
        cleanDownloads()
    case .missing:
        skip("~/.Trash: skipped (optional permission)")
        skip("~/Downloads: skipped (optional permission)")
    case .failed(let reason):
        fail("the Trash and Downloads were skipped: \(reason)")
    }
    cleanDocker()
    cleanOrphans(installed)
}

enum DiskAccess { case granted, missing, failed(String) }

/// Only looks at folders that macOS denies silently. Opening ~/Downloads without permission
/// would show a dialog instead, and the nightly job would hang waiting for a click.
/// EPERM is how macOS reports the missing permission; anything else is a real error.
func fullDiskAccess() -> DiskAccess {
    #if TESTING
    if testEnv["NC_TEST_NO_ACCESS"] != nil { return .missing }
    #endif
    for folder in [".Trash", "Library/Safari"] {
        let fd = openFolder(home, folder)
        var code = fd < 0 ? errno : 0
        if fd >= 0 {
            errno = 0
            if list(fd) == nil { code = errno == 0 ? EIO : errno }
            close(fd)
        }
        if code == EPERM { return .missing }
        if code != 0 && code != ENOENT { return .failed("~/\(folder): \(String(cString: strerror(code)))") }
    }
    return .granted
}

func cleanDownloads() {
    let names = children("Downloads")
    // "movie.mkv.part" also protects the placeholder "movie.mkv" that Firefox creates.
    let bases = Set(names.filter { partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        .map { ($0 as NSString).deletingPathExtension })
    let now = currentTime()
    sweep("Downloads", zone: .userContent) { name, info in
        if name == ".localized" { return .keep }
        let age = now - max(modified(info), TimeInterval(info.st_ctimespec.tv_sec))
        if age < recentDownloadSeconds { return .keep }
        let partial = partialExtensions.contains((name as NSString).pathExtension.lowercased())
        return (partial || bases.contains(name)) && age < partialDownloadMaxAgeDays * day ? .keep : .delete
    }
}

// MARK: - Docker (through its local API; volumes and named images are never touched)

func docker(_ socket: String, _ method: String, _ path: String, _ filters: [String: [String]]? = nil) -> (status: Int, json: Any?)? {
    var url = "http://localhost" + path
    if let filters, let data = try? JSONSerialization.data(withJSONObject: filters),
       let text = String(data: data, encoding: .utf8)?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
        url += (path.contains("?") ? "&" : "?") + "filters=" + text
    }
    guard let data = capture("/usr/bin/curl", ["-q", "-s", "--max-time", "120", "--unix-socket", socket, "-X", method,
                                               "-w", "\n%{http_code}", url]), lastExitStatus == 0 else { return nil }
    let text = String(decoding: data, as: UTF8.self)
    guard let cut = text.lastIndex(of: "\n"), let status = Int(text[text.index(after: cut)...]) else { return nil }
    return (status, try? JSONSerialization.jsonObject(with: Data(text[..<cut].utf8)))
}
func dockerAge(_ value: Any?) -> Double? {
    if let seconds = value as? Double { return (Date().timeIntervalSince1970 - seconds) / day }
    guard let text = value as? String, !text.hasPrefix("0001"), text.count >= 19 else { return nil }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: "UTC")
    format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return format.date(from: String(text.prefix(19))).map { -$0.timeIntervalSinceNow / day }
}
func cleanDocker() {
    guard let socket = dockerSockets.first(where: { docker($0, "GET", "/_ping")?.status == 200 }) else {
        return skip("Docker is not running")
    }
    // 1. Containers that stopped more than 7 days ago (v=0 keeps their volumes).
    var tally = Tally()
    if let reply = docker(socket, "GET", "/containers/json?all=true&size=true", ["status": ["exited", "dead", "created"]]),
       reply.status == 200, let containers = reply.json as? [[String: Any]] {
        for container in containers {
            guard let id = container["Id"] as? String, id.allSatisfy(\.isHexDigit), !id.isEmpty,
                  let detail = docker(socket, "GET", "/containers/\(id)/json")?.json as? [String: Any],
                  let state = detail["State"] as? [String: Any], state["Running"] as? Bool == false,
                  let age = dockerAge(state["FinishedAt"]) ?? dockerAge(detail["Created"]), age > dockerMinAgeDays else { continue }
            if !dryRun, docker(socket, "DELETE", "/containers/\(id)?v=0&force=0")?.status != 204 {
                fail("Docker container \(id.prefix(12)) could not be removed"); continue
            }
            tally.items += 1
            tally.bytes += (container["SizeRw"] as? NSNumber)?.int64Value ?? 0
        }
    } else { fail("Docker containers could not be listed") }
    report("Docker containers stopped for over 7 days", tally); add(tally)

    // 2. Dangling images only (no name and no tag).
    dockerPrune(socket, "Docker dangling images", "/images/prune", ["dangling": ["true"]]) {
        guard let images = docker(socket, "GET", "/images/json", ["dangling": ["true"]])?.json as? [[String: Any]] else { return nil }
        return Tally(bytes: images.reduce(0) { $0 + (($1["Size"] as? NSNumber)?.int64Value ?? 0) }, items: images.count)
    }
    // 3. Build cache not used in the last 7 days.
    dockerPrune(socket, "Docker build cache unused for over 7 days", "/build/prune?all=true", ["until": ["168h"]]) {
        guard let usage = docker(socket, "GET", "/system/df?type=build-cache")?.json as? [String: Any] else { return nil }
        let old = (usage["BuildCache"] as? [[String: Any]] ?? []).filter {
            $0["InUse"] as? Bool != true && (dockerAge($0["LastUsedAt"]) ?? dockerAge($0["CreatedAt"]) ?? 0) > dockerMinAgeDays
        }
        return Tally(bytes: old.reduce(0) { $0 + (($1["Size"] as? NSNumber)?.int64Value ?? 0) }, items: old.count)
    }
}
func dockerPrune(_ socket: String, _ label: String, _ path: String, _ filters: [String: [String]], preview: () -> Tally?) {
    if dryRun {
        guard let tally = preview() else { return fail("\(label): could not be listed") }
        report(label, tally); return add(tally)
    }
    guard let reply = docker(socket, "POST", path, filters), reply.status == 200, let json = reply.json as? [String: Any] else {
        return fail("\(label): could not be cleaned")
    }
    let deleted = (json["ImagesDeleted"] as? [Any] ?? json["CachesDeleted"] as? [Any] ?? []).count
    let tally = Tally(bytes: (json["SpaceReclaimed"] as? NSNumber)?.int64Value ?? 0, items: deleted)
    report(label, tally); add(tally)
}

// MARK: - Leftovers of uninstalled apps

func cleanOrphans(_ installed: Installed) {
    guard installed.ids.count >= 5 else { return skip("uninstalled apps: the list of installed apps looks incomplete") }
    func vendor(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
    let vendors = Set(installed.ids.map(vendor))
    let reverseDNS = try! NSRegularExpression(pattern: "^(com|org|net|io|app|dev|co|me|us|md|notion|de|fr|ai)\\.[A-Za-z0-9-]+\\.[A-Za-z0-9._-]+$")
    /// Bundle-ID style name whose vendor has no app installed.
    func isOrphan(_ name: String) -> Bool {
        reverseDNS.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            && !["com.apple", "com.anthropic", "com.mbarra"].contains(vendor(name)) && !vendors.contains(vendor(name))
    }
    for folder in ["Library/Caches", "Library/Logs", "Library/Saved Application State"] {
        sweep(folder, minAgeDays: orphanMinAgeDays) { name, _ in
            isOrphan(name.replacingOccurrences(of: ".savedState", with: "")) ? .delete : .keep
        }
    }
    let preferences = children("Library/Preferences").filter { $0.hasSuffix(".plist") && isOrphan(String($0.dropLast(6))) }
    let support = children("Library/Application Support").filter(isOrphan)
    if !preferences.isEmpty { note("possible leftovers in Preferences, kept: \(brief(preferences))") }
    if !support.isEmpty { note("possible leftovers in Application Support, kept: \(brief(support))") }

    let listed = Set(cacheTargets.map { String($0.dir.split(separator: "/")[0]) } + ["Macade", macadeID, "claude-cli-nodejs"])
    let others = children("Library/Caches").filter {
        !listed.contains($0) && !isProtected(home + "/Library/Caches/" + $0) && !isOrphan($0) && $0 != ".DS_Store"
    }
    if !others.isEmpty { note("caches not on the cleanup list, kept: \(brief(others))") }
}

// MARK: - Main

setlinebuf(stdout)
if mode == "--check-access" {
    var ok = false
    if case .granted = fullDiskAccess() { ok = true }
    let readable = ok ? list(openFolder(home, "Downloads")) != nil : false
    print("Trash: \(ok ? "ok" : "denied")   Downloads: \(readable ? "ok" : ok ? "denied" : "not tried")")
    print("FULL_DISK_ACCESS=\(ok && readable ? "yes" : "no")")
    exit(ok && readable ? 0 : 3)
}

let stateFolder = home + "/Library/Application Support/Mac Nightly Clean"
mkdir(stateFolder, 0o700)
let lock = open(stateFolder + "/lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { die("Another cleanup is already running.") }
let activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .background], reason: "Nightly cleanup")
if !dryRun { openLog() }

let stamp = DateFormatter()
stamp.locale = Locale(identifier: "en_US_POSIX")
stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
say("=== Mac Nightly Clean  \(stamp.string(from: Date()))\(dryRun ? "  DRY RUN, nothing is deleted" : "") ===")

guard let nowRunning = scanRunning(), let nowOpen = scanOpenFiles() else {
    fail("could not check open apps and files: nothing was cleaned")
    exit(1)
}
running = nowRunning
openFiles = nowOpen
let installed = scanInstalled()

section = "Macade"
say("[Macade]")
cleanMacade(installed)
section = "System"
say("[System]")
cleanSystem(installed)

let macade = totals["Macade"] ?? Tally(), system = totals["System"] ?? Tally()
say("[Summary]")
say("  \(dryRun ? "Would free" : "Freed")  Macade: \(human(macade.bytes))   System: \(human(system.bytes))   Total: \(human(macade.bytes + system.bytes))")
say("  Errors: \(errorCount)")
ProcessInfo.processInfo.endActivity(activity)
exit(0)
