// Puts what an Android TV is playing into macOS Now Playing (menu bar, Control Center, notch).
// A small Android reader (android/TvMedia.java) runs on the TV over adb and streams one JSON line
// per second with any app's title, position, length and artwork; it also takes playback commands.
import AppKit
import AVFoundation
import MediaPlayer

// launchd's PATH has no Homebrew, so look for adb in the usual places
let adbPath = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb",
               (ProcessInfo.processInfo.environment["ANDROID_HOME"] ?? "/nonexistent") + "/platform-tools/adb",
               NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"]
    .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/adb"
// the TV's network name; `defaults write local.tvnowplaying tvName "<name>"` picks one TV when there are several
var tvName = UserDefaults.standard.string(forKey: "tvName") ?? "TV"
let home = NSHomeDirectory() + "/Library/Application Support/TV Now Playing"
let dexOnBox = "/data/local/tmp/tvmedia.dex"

struct Now: Equatable {
    var pkg = "", state = 0, posMs = 0, durMs = 0, title = "", subtitle = "", artKey = ""
    var playing: Bool { state == 3 || state == 6 } // 6 = buffering
}

/// One reader line -> Now (nil when nothing is playing or paused), plus the artwork bytes if sent.
func parse(_ line: String) -> (Now?, Data?) {
    guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let pkg = o["pkg"] as? String, let title = o["title"] as? String, !title.isEmpty else { return (nil, nil) }
    let n = Now(pkg: pkg, state: o["state"] as? Int ?? 0, posMs: o["pos"] as? Int ?? 0, durMs: o["dur"] as? Int ?? 0,
                title: title, subtitle: o["subtitle"] as? String ?? "", artKey: o["artKey"] as? String ?? "")
    return (n, (o["art"] as? String).flatMap { Data(base64Encoded: $0) })
}

func selfTest() {
    let (n, art) = parse(#"{"pkg":"com.nuvio.app","state":3,"pos":2248642,"dur":2556416,"title":"Cupertino","subtitle":"S1:E5 – Celeste","artKey":"k","art":"aGk="}"#)
    precondition(n == Now(pkg: "com.nuvio.app", state: 3, posMs: 2248642, durMs: 2556416, title: "Cupertino", subtitle: "S1:E5 – Celeste", artKey: "k"))
    precondition(art == Data("hi".utf8))
    precondition(parse("{}").0 == nil)
    precondition(safePackage("com.nuvio.app") && !safePackage("a;reboot") && !safePackage("a/b"))
}

/// Package names come from the TV and end up in a shell command and a file name: allow only real package names.
func safePackage(_ p: String) -> Bool { p.range(of: #"^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$"#, options: .regularExpression) != nil }

@discardableResult
func run(_ path: String, _ args: [String], timeout: Double = 15) -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let killer = DispatchWorkItem { p.terminate() } // never hang on a dead network
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    killer.cancel()
    return String(decoding: data, as: UTF8.self)
}

/// Finds Android TVs on the network (they advertise the Android TV Remote service over mDNS):
/// returns each one's name and IPv4 address, the one named in the tvName setting first.
final class Finder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var found: [NetService] = []
    private var results: [(name: String, ip: String)] = []
    private var done: (([(name: String, ip: String)]) -> Void)?

    func find(_ done: @escaping ([(name: String, ip: String)]) -> Void) { // call on the main thread
        guard self.done == nil else { return }
        self.done = done
        results = []
        browser.delegate = self
        browser.searchForServices(ofType: "_androidtvremote2._tcp.", inDomain: "local.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.finish() }
    }
    func netServiceBrowser(_ b: NetServiceBrowser, didFind s: NetService, moreComing: Bool) {
        found.append(s)
        s.delegate = self
        s.resolve(withTimeout: 5)
    }
    func netServiceDidResolveAddress(_ s: NetService) {
        for d in s.addresses ?? [] {
            let ip = d.withUnsafeBytes { raw -> String? in
                let sa = raw.load(as: sockaddr.self)
                guard sa.sa_family == sa_family_t(AF_INET) else { return nil }
                var a = raw.load(as: sockaddr_in.self).sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
                return String(cString: buf)
            }
            if let ip, !results.contains(where: { $0.name == s.name }) { results.append((s.name, ip)); return }
        }
    }
    private func finish() {
        browser.stop()
        found.forEach { $0.stop() }
        found = []
        let preferred = UserDefaults.standard.string(forKey: "tvName")
        done?(results.filter { $0.name == preferred } + results.filter { $0.name != preferred })
        done = nil
    }
}

final class Helper: NSObject, NSApplicationDelegate {
    let center = MPNowPlayingInfoCenter.default()
    let finder = Finder()
    var host = UserDefaults.standard.string(forKey: "host")
    var device: String { "\(host ?? "none"):5555" }
    var toReader: FileHandle?
    var last: Now?
    var art: [String: MPMediaItemArtwork] = [:]   // by artKey (episode artwork) or "icon:<pkg>"
    var fetching: Set<String> = []

    // The notch only shows an app that outputs non-zero audio (exact silence is ignored),
    // so play inaudible noise (~-100 dB) while the TV item is shown.
    let engine: AVAudioEngine = {
        let e = AVAudioEngine()
        let fmt = e.outputNode.inputFormat(forBus: 0)
        let noise = AVAudioSourceNode { _, _, _, buffers in
            for b in UnsafeMutableAudioBufferListPointer(buffers) {
                let n = Int(b.mDataByteSize) / MemoryLayout<Float>.size
                let p = b.mData!.bindMemory(to: Float.self, capacity: n)
                for i in 0..<n { p[i] = Float.random(in: -1e-5...1e-5) }
            }
            return noErr
        }
        e.attach(noise)
        e.connect(noise, to: e.mainMixerNode, format: fmt)
        return e
    }()

    // fallback thumbnail: a TV symbol on a dark tile
    let tvArtwork: MPMediaItemArtwork = {
        let size = NSSize(width: 300, height: 300)
        let img = NSImage(size: size, flipped: false) { r in
            NSColor(white: 0.15, alpha: 1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 60, yRadius: 60).fill()
            let cfg = NSImage.SymbolConfiguration(pointSize: 150, weight: .regular).applying(.init(paletteColors: [.white]))
            if let sym = NSImage(systemSymbolName: "tv", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = sym.size
                sym.draw(in: NSRect(x: (r.width - s.width) / 2, y: (r.height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in img }
    }()

    func applicationDidFinishLaunching(_ n: Notification) {
        let cmds = MPRemoteCommandCenter.shared()
        func on(_ c: MPRemoteCommand, _ line: @escaping (MPRemoteCommandEvent) -> String) {
            c.addTarget { e in self.send(line(e)); return .success }
        }
        on(cmds.togglePlayPauseCommand) { _ in "toggle" }
        // macOS is always told "playing" (to keep the island while paused), so its button sends pause even when
        // the TV is paused: let the TV pick play or pause from its real state
        on(cmds.playCommand) { _ in "toggle" }
        on(cmds.pauseCommand) { _ in "toggle" }
        on(cmds.stopCommand) { _ in "stop" }
        cmds.skipForwardCommand.preferredIntervals = [10]
        cmds.skipBackwardCommand.preferredIntervals = [10]
        on(cmds.skipForwardCommand) { _ in "skip 10000" }
        on(cmds.skipBackwardCommand) { _ in "skip -10000" }
        on(cmds.changePlaybackPositionCommand) { e in
            "seek \(Int(((e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0) * 1000))"
        }
        if CommandLine.arguments.contains("--demo") { demo() } else { quitOtherCopies(); installLoginItem(); connect() }
    }

    /// The newest copy wins: two copies (Homebrew and a DMG one, say) would fight over the notch and the login item.
    func quitOtherCopies() {
        let me = NSRunningApplication.current
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "") where other != me {
            other.terminate()
        }
    }

    /// Starts the app at every login, and again if it quits, from wherever it is installed (Homebrew or
    /// install.sh): writes the LaunchAgent once, and again when the app has moved. launchd starts it through
    /// `open`, because macOS Now Playing ignored the app when launchd ran its binary directly.
    func installLoginItem() {
        let agent = NSHomeDirectory() + "/Library/LaunchAgents/local.tvnowplaying.plist"
        let plist: [String: Any] = [
            "Label": "local.tvnowplaying",
            "ProgramArguments": ["/usr/bin/open", "-W", Bundle.main.bundlePath],
            "RunAtLoad": true,
            "KeepAlive": true,
        ]
        let domain = "gui/\(getuid())"
        let loaded = !run("/bin/launchctl", ["print", "\(domain)/local.tvnowplaying"], timeout: 5).isEmpty
        if loaded, let old = NSDictionary(contentsOfFile: agent), old.isEqual(to: plist) { return }
        try? FileManager.default.createDirectory(atPath: (agent as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard (plist as NSDictionary).write(toFile: agent, atomically: true) else { return }
        DispatchQueue.global().async {
            run("/bin/launchctl", ["bootout", "\(domain)/local.tvnowplaying"])
            run("/bin/launchctl", ["bootstrap", domain, agent])
        }
    }

    /// `--demo`: a sample movie with drawn artwork and no TV, for screenshots and for trying the island.
    /// `--demo --tour` also opens the island and presses its buttons by itself.
    var demoNow: Now?
    func demo() {
        let img = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.99, green: 0.65, blue: 0.3, alpha: 1),
                                NSColor(srgbRed: 0.5, green: 0.2, blue: 0.55, alpha: 1)])!.draw(in: r, angle: -90)
            NSColor(srgbRed: 1, green: 0.88, blue: 0.55, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 100, y: 110, width: 100, height: 100)).fill()
            NSColor(srgbRed: 0.12, green: 0.1, blue: 0.24, alpha: 1).setFill()
            let hills = NSBezierPath()
            hills.move(to: .zero)
            hills.curve(to: NSPoint(x: 300, y: 80), controlPoint1: NSPoint(x: 90, y: 180), controlPoint2: NSPoint(x: 200, y: 10))
            hills.line(to: NSPoint(x: 300, y: 0))
            hills.close()
            hills.fill()
            return true
        }
        art["demo"] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        tvName = "Living Room TV"
        demoNow = Now(pkg: "com.nuvio.app", state: 3, posMs: 312_000, durMs: 596_000,
                      title: "Big Buck Bunny", subtitle: "Blender Foundation · 2008", artKey: "demo")
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            guard var n = self.demoNow else { return }
            if n.playing { n.posMs = min(n.durMs, n.posMs + 1000) }
            self.demoNow = n
            self.publish(n)
        }
        if CommandLine.arguments.contains("--tour") { // a scripted walk-through, for recording the README demo
            let steps: [(Double, () -> Void)] = [
                (2, { if let n = self.last { self.island.open(n) } }),
                (4.5, { self.send("toggle") }), (6, { self.send("toggle") }),
                (7, { self.send("skip 10000") }), (8, { self.send("skip 10000") }),
                (10, { self.island.close() }),
            ]
            for (t, step) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: step) }
        }
    }

    // Clicking the artwork in Now Playing activates this app: expand the island out of the notch.
    let launchedAt = Date()
    lazy var island = Island(helper: self)

    func applicationDidBecomeActive(_ n: Notification) {
        guard Date().timeIntervalSince(launchedAt) > 5, let now = last else { NSApp.hide(nil); return } // ignore launch-time activation
        island.open(now)
    }

    func currentArt(_ n: Now) -> NSImage? {
        (art[n.artKey] ?? art["icon:\(n.pkg)"])?.image(at: NSSize(width: 144, height: 144))
    }

    @objc func back10() { send("skip -10000") }
    @objc func forward10() { send("skip 10000") }
    @objc func playPause() { send("toggle") }

    func appName(_ pkg: String) -> String {
        [
            "com.nuvio.app": "Nuvio", "com.google.android.youtube.tv": "YouTube",
            "com.lagradost.cloudstream3": "CloudStream",
            "com.smartdevice.tv.aircast": "AirCast", "com.xiaomi.mitv.smartshare": "Mi Share",
        ][pkg] ?? pkg
    }

    func query(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "" }

    /// What "open on the Mac" means for the app on the TV: its Mac app if installed, else its page on the web.
    func macAction(_ now: Now) -> (title: String, url: URL?) {
        let q = query("\(now.title) \(now.subtitle)".trimmingCharacters(in: .whitespaces))
        switch now.pkg {
        case "com.google.android.youtube.tv":
            return ("Find on YouTube", URL(string: "https://www.youtube.com/results?search_query=\(q)"))
        case _ where videoApps.contains(now.pkg):
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.nuvio.media.desktop") {
                // nuvio://meta?type=series&id=tt… opens the title's page (format from Nuvio's AppUrlBridge)
                if let id = imdbID(now) { return ("Open in Nuvio", URL(string: "nuvio://meta?type=\(kind(now))&id=\(id)")) }
                return ("Open Nuvio", app)
            }
            if let id = imdbID(now) { return ("Open on IMDb", URL(string: "https://www.imdb.com/title/\(id)/")) }
            return ("Search the Web", URL(string: "https://www.google.com/search?q=\(q)"))
        default:
            return ("Search the Web", URL(string: "https://www.google.com/search?q=\(q)"))
        }
    }

    @objc func openOnMac() { if let now = last, let url = macAction(now).url { island.close(); NSWorkspace.shared.open(url) } }
    @objc func openTrakt() { if let now = last, let url = traktURL(now) { island.close(); NSWorkspace.shared.open(url) } }

    // Shows and movies: find the IMDb ID once per title (Stremio's public Cinemeta catalog, no key needed),
    // so Nuvio, IMDb and Trakt can open the exact title instead of a search.
    let videoApps: Set<String> = ["com.nuvio.app", "com.lagradost.cloudstream3"]
    var imdb: [String: String] = [:]   // "series|Cupertino" -> "tt33270224"
    var year: [String: String] = [:]   // "movie|Inception" -> "2010", for Trakt movie pages
    var lookingUp: Set<String> = []

    /// Nuvio subtitles look like "S1:E5 – Celeste": then the title is a series, otherwise a movie.
    func kind(_ now: Now) -> String {
        now.subtitle.range(of: #"^S\d+:E\d+"#, options: .regularExpression) != nil ? "series" : "movie"
    }

    func lookUpIMDb(_ now: Now) {
        let key = "\(kind(now))|\(now.title)"
        guard videoApps.contains(now.pkg), imdb[key] == nil, !lookingUp.contains(key),
              let url = URL(string: "https://v3-cinemeta.strem.io/catalog/\(kind(now))/top/search=\(query(now.title)).json") else { return }
        lookingUp.insert(key)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let metas = ((data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["metas"] as? [[String: Any]]) ?? []
            let exact = metas.first { ($0["name"] as? String)?.caseInsensitiveCompare(now.title) == .orderedSame }
            let id = ((exact ?? metas.first)?["imdb_id"] ?? (exact ?? metas.first)?["id"]) as? String
            let released = ((exact ?? metas.first)?["releaseInfo"] as? String).map { String($0.prefix(4)) }
            DispatchQueue.main.async {
                self.lookingUp.remove(key) // a failed lookup is retried next time the title shows up
                if let id, id.hasPrefix("tt") { self.imdb[key] = id }
                if let released, Int(released) != nil { self.year[key] = released }
            }
        }.resume()
    }

    func imdbID(_ now: Now) -> String? { imdb["\(kind(now))|\(now.title)"] }

    /// Trakt's web app (app.trakt.tv) page for the episode or movie. Trakt names pages by a slug of the title.
    /// shortcut: the slug is built from the title (plus year for movies); a show sharing its name with another
    /// can get a different slug on Trakt. A Trakt API client ID would give the exact slug.
    func traktURL(_ now: Now) -> URL? {
        guard videoApps.contains(now.pkg) else { return nil }
        let slug = now.title.folding(options: .diacriticInsensitive, locale: nil).lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if kind(now) == "series" {
            let se = now.subtitle.split(whereSeparator: { !$0.isNumber }).prefix(2).compactMap { Int($0) } // "S1:E6 – …"
            let episode = se.count == 2 ? "/seasons/\(se[0])/episodes/\(se[1])" : ""
            return URL(string: "https://app.trakt.tv/shows/\(slug)\(episode)")
        }
        if let y = year["movie|\(now.title)"] { return URL(string: "https://app.trakt.tv/movies/\(slug)-\(y)") }
        return URL(string: "https://app.trakt.tv/search?q=\(query(now.title))")
    }

    /// Puts the box to sleep; over HDMI-CEC that also turns the TV off.
    @objc func turnOffTV() {
        island.close()
        let dev = device
        DispatchQueue.global().async { run(adbPath, ["-s", dev, "shell", "input", "keyevent", "KEYCODE_SLEEP"]) }
    }

    func send(_ line: String) {
        if var n = demoNow { // the demo plays the commands itself
            let w = line.split(separator: " ")
            if w.first == "toggle" { n.state = n.playing ? 2 : 3 }
            if w.first == "skip", w.count == 2, let d = Int(w[1]) { n.posMs = max(0, n.posMs + d) }
            if w.first == "seek", w.count == 2, let t = Int(w[1]) { n.posMs = t }
            demoNow = n
            publish(n)
            return
        }
        try? toReader?.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Connects to the last TV, or finds one on the network: Chromecasts and Google TVs advertise
    /// the same service without accepting adb, so each found TV is tried until one connects.
    /// host and tvName change only on the main thread; the slow adb calls run in the background.
    func connect() {
        DispatchQueue.main.async {
            let saved = self.host
            DispatchQueue.global().async {
                if let saved, self.tryStart(saved) { return }
                DispatchQueue.main.async {
                    self.finder.find { tvs in
                        DispatchQueue.global().async {
                            for tv in tvs where self.tryStart(tv.ip) {
                                DispatchQueue.main.async {
                                    self.host = tv.ip
                                    tvName = tv.name
                                    UserDefaults.standard.set(tv.ip, forKey: "host")
                                    UserDefaults.standard.set(tv.name, forKey: "tvName")
                                }
                                return
                            }
                            self.retryLater()
                        }
                    }
                }
            }
        }
    }

    func retryLater() {
        DispatchQueue.main.async { self.publish(nil) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { self.connect() }
    }

    func tryStart(_ ip: String) -> Bool {
        let dev = "\(ip):5555"
        guard run(adbPath, ["connect", dev], timeout: 8).contains("connected to"),
              let dex = Bundle.main.path(forResource: "tvmedia", ofType: "dex") else { return false }
        run(adbPath, ["-s", dev, "push", dex, dexOnBox]) // 11 KB; keeps the TV in step with this build
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: adbPath)
        p.arguments = ["-s", dev, "shell", "CLASSPATH=\(dexOnBox) app_process / TvMedia"]
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        DispatchQueue.main.async { self.toReader = inp.fileHandleForWriting }
        DispatchQueue.global().async { self.readLines(out.fileHandleForReading, p) }
        return true
    }

    func readLines(_ h: FileHandle, _ p: Process) {
        var buf = Data()
        var watchdog: DispatchWorkItem?
        func arm() { // reader prints every second; 10 s of silence means the box went away
            watchdog?.cancel()
            let w = DispatchWorkItem { p.terminate() }
            watchdog = w
            DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: w)
        }
        arm()
        while true {
            let chunk = h.availableData
            if chunk.isEmpty { break }
            arm()
            buf.append(chunk)
            while let nl = buf.firstIndex(of: 0x0A) {
                let line = String(decoding: buf[buf.startIndex..<nl], as: UTF8.self)
                buf.removeSubrange(buf.startIndex...nl)
                let (now, artData) = parse(line)
                DispatchQueue.main.async {
                    if let now, let artData, let img = NSImage(data: artData) {
                        self.art = self.art.filter { $0.key.hasPrefix("icon:") } // one episode picture at a time
                        self.art[now.artKey] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                    }
                    self.publish(now)
                }
            }
        }
        watchdog?.cancel()
        p.terminate()
        connect() // reader ended: box rebooted, Wi-Fi dropped or IP changed
    }

    func artwork(for n: Now) -> MPMediaItemArtwork {
        if let a = art[n.artKey], !n.artKey.isEmpty { return a } // the app's own artwork for this item
        let key = "icon:\(n.pkg)"
        if let a = art[key] { return a }
        if let img = NSImage(contentsOfFile: "\(home)/icons/\(n.pkg).png") {
            art[key] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            return art[key]!
        }
        if !fetching.contains(n.pkg) { // once per app per run; a failure keeps the TV symbol
            fetching.insert(n.pkg)
            let dev = device, pkg = n.pkg
            guard safePackage(pkg) else { return tvArtwork }
            DispatchQueue.global().async { // the reader's icon mode prints the launcher icon as a base64 PNG
                let b64 = run(adbPath, ["-s", dev, "shell", "CLASSPATH=\(dexOnBox) app_process / TvMedia icon \(pkg) 2>/dev/null"], timeout: 120)
                guard let png = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                      png.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return }
                try? FileManager.default.createDirectory(atPath: "\(home)/icons", withIntermediateDirectories: true)
                try? png.write(to: URL(fileURLWithPath: "\(home)/icons/\(pkg).png"))
            }
        }
        return tvArtwork
    }

    // The island stays while paused, until the close button removes it or it has been paused 10 minutes
    // (the inaudible audio that keeps it there also keeps the Mac from idle sleep).
    var dismissed: String?          // "pkg|title" removed with the close button, until it plays again
    var paused: (key: String, since: Date)?

    func clearNowPlaying() {
        if center.nowPlayingInfo != nil { center.nowPlayingInfo = nil; center.playbackState = .stopped }
        if engine.isRunning { engine.stop() }
    }

    @objc func dismiss() {
        if let n = last { dismissed = "\(n.pkg)|\(n.title)" }
        island.close()
        clearNowPlaying()
    }

    func publish(_ n: Now?) {
        defer { last = n }
        guard let n else { clearNowPlaying(); return }
        let key = "\(n.pkg)|\(n.title)"
        if n.playing { dismissed = nil; paused = nil } else if paused?.key != key { paused = (key, Date()) }
        if dismissed == key || (paused.map { Date().timeIntervalSince($0.since) > 10 * 60 } ?? false) {
            if island.isVisible { island.close() }
            clearNowPlaying()
            return
        }
        if !engine.isRunning { try? engine.start() }
        let pos = Double(n.posMs) / 1000
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: n.title,
            MPMediaItemPropertyArtist: n.subtitle.isEmpty ? tvName : n.subtitle,
            MPMediaItemPropertyAlbumTitle: tvName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: pos,
            MPNowPlayingInfoPropertyPlaybackRate: n.playing ? 1.0 : 0.0,
            MPMediaItemPropertyArtwork: artwork(for: n),
            // the notch needs a length; live streams have none, so give them a placeholder hour ahead
            MPMediaItemPropertyPlaybackDuration: n.durMs > 0 ? Double(n.durMs) / 1000 : pos + 3600,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        // always "playing" (rate 0 when paused): macOS drops a paused item from the island after a few seconds
        center.playbackState = .playing
        if island.isVisible { island.show(n) }
        lookUpIMDb(n)
    }
}

func clock(_ ms: Int) -> String {
    let s = max(0, ms) / 1000
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// A white SF Symbol button that brightens on hover, for the island's controls and actions.
final class IslandButton: NSButton {
    var circle = false
    private var hovering = false { didSet { needsDisplay = true } }

    convenience init(_ symbol: String, size: CGFloat, label: String, circle: Bool, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        self.circle = circle
        isBordered = false
        imagePosition = .imageOnly
        set(symbol, size: size)
        contentTintColor = .white
        toolTip = label
        setAccessibilityLabel(label)
        self.target = target
        self.action = action
        wantsLayer = true
        alphaValue = circle ? 0.85 : 0.95
    }

    func set(_ symbol: String, size: CGFloat) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovering = true; alphaValue = 1 }
    override func mouseExited(with e: NSEvent) { hovering = false; alphaValue = circle ? 0.85 : 0.95 }
    override func draw(_ r: NSRect) {
        if circle || hovering {
            NSColor.white.withAlphaComponent(hovering ? 0.22 : 0.12).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: circle ? 0 : 2, dy: circle ? 0 : 2)).fill()
        }
        super.draw(r)
    }
}

/// Thin rounded progress track, white on the island's black.
final class Progress: NSView {
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
    override func draw(_ r: NSRect) {
        let rad = bounds.height / 2
        NSColor.white.withAlphaComponent(0.2).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: rad, yRadius: rad).fill()
        var f = bounds
        f.size.width = max(bounds.height, bounds.width * min(max(fraction, 0), 1))
        NSColor.white.setFill()
        NSBezierPath(roundedRect: f, xRadius: rad, yRadius: rad).fill()
    }
}

/// The expanded island: a black panel that grows out of the notch, in the Dynamic Island's own look,
/// with the artwork, title, progress, playback controls and actions. Click outside or press Esc to close.
final class Island: NSPanel {
    unowned let helper: Helper
    let W: CGFloat = 460, H: CGFloat = 224
    let content = FlippedView()
    let artView = NSView()
    let appIcon = NSImageView()
    let appLabel = NSTextField(labelWithString: ""), tvLabel = NSTextField(labelWithString: "")
    let titleLabel = NSTextField(labelWithString: ""), subLabel = NSTextField(labelWithString: ""), stateLabel = NSTextField(labelWithString: "")
    let elapsed = NSTextField(labelWithString: ""), remaining = NSTextField(labelWithString: "")
    let bar = Progress()
    var play: IslandButton!, openBtn: IslandButton!, traktBtn: IslandButton!
    var outsideClick: Any?, escKey: Any?

    final class FlippedView: NSView { override var isFlipped: Bool { true } }

    init(helper: Helper) {
        self.helper = helper
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) // over the menu bar, under the system's Dynamic Island
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        appearance = NSAppearance(named: .darkAqua)
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.layer?.cornerRadius = 32
        root.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner] // bottom corners only: flush with the screen top
        root.layer?.masksToBounds = true
        contentView = root
        content.frame = NSRect(x: 0, y: 0, width: W, height: H)
        content.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        root.addSubview(content)
        build()
    }

    var notch: NSRect {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        let f = screen.frame
        let h = max(screen.safeAreaInsets.top, 32)
        var w: CGFloat = 200
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea { w = f.width - l.width - r.width }
        return NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
    }

    func label(_ f: NSTextField, _ font: NSFont, _ alpha: CGFloat, _ frame: NSRect) {
        f.font = font
        f.textColor = NSColor.white.withAlphaComponent(alpha)
        f.lineBreakMode = .byTruncatingTail
        f.frame = frame
        content.addSubview(f)
    }

    func build() {
        let top = notch.height  // the notch hides this band; only its sides show
        let pad: CGFloat = 22
        // band beside the notch: app on the left, TV on the right
        appIcon.frame = NSRect(x: pad, y: (top - 16) / 2, width: 16, height: 16)
        content.addSubview(appIcon)
        label(appLabel, .systemFont(ofSize: 12, weight: .semibold), 0.9, NSRect(x: pad + 22, y: (top - 16) / 2, width: 120, height: 16))
        label(tvLabel, .systemFont(ofSize: 12, weight: .medium), 0.55, NSRect(x: W - pad - 140, y: (top - 16) / 2, width: 140, height: 16))
        tvLabel.alignment = .right

        let y0 = top + 14
        artView.frame = NSRect(x: pad, y: y0, width: 76, height: 76)
        artView.wantsLayer = true
        artView.layer?.contentsGravity = .resizeAspectFill
        artView.layer?.cornerRadius = 14
        artView.layer?.masksToBounds = true
        content.addSubview(artView)
        let tx = pad + 76 + 14, tw = W - tx - pad - 2 * 30 - 8 // leave room for the two action circles
        label(titleLabel, .systemFont(ofSize: 16, weight: .semibold), 1, NSRect(x: tx, y: y0 + 8, width: tw, height: 20))
        label(subLabel, .systemFont(ofSize: 13), 0.7, NSRect(x: tx, y: y0 + 31, width: tw, height: 17))
        label(stateLabel, .systemFont(ofSize: 11, weight: .medium), 0.45, NSRect(x: tx, y: y0 + 52, width: tw, height: 14))

        openBtn = IslandButton("arrow.up.forward.app", size: 12, label: "Open on Mac", circle: true, target: helper, action: #selector(Helper.openOnMac))
        traktBtn = IslandButton("list.and.film", size: 12, label: "Open on Trakt", circle: true, target: helper, action: #selector(Helper.openTrakt))
        openBtn.frame = NSRect(x: W - pad - 30 - 8 - 30, y: y0 + 6, width: 30, height: 30)
        traktBtn.frame = NSRect(x: W - pad - 30, y: y0 + 6, width: 30, height: 30)
        content.addSubview(openBtn)
        content.addSubview(traktBtn)

        let yb = y0 + 76 + 18
        bar.frame = NSRect(x: pad, y: yb, width: W - 2 * pad, height: 5)
        content.addSubview(bar)
        let mono = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label(elapsed, mono, 0.55, NSRect(x: pad, y: yb + 10, width: 100, height: 14))
        label(remaining, mono, 0.55, NSRect(x: W - pad - 100, y: yb + 10, width: 100, height: 14))
        remaining.alignment = .right

        // playback row, centred; power on the far right
        let yc = yb + 28
        let back = IslandButton("gobackward.10", size: 20, label: "Back 10 seconds", circle: false, target: helper, action: #selector(Helper.back10))
        play = IslandButton("pause.fill", size: 26, label: "Play or pause", circle: false, target: helper, action: #selector(Helper.playPause))
        let fwd = IslandButton("goforward.10", size: 20, label: "Forward 10 seconds", circle: false, target: helper, action: #selector(Helper.forward10))
        back.frame = NSRect(x: W / 2 - 22 - 34 - 44, y: yc, width: 44, height: 44)
        play.frame = NSRect(x: W / 2 - 24, y: yc - 2, width: 48, height: 48)
        fwd.frame = NSRect(x: W / 2 + 22 + 34, y: yc, width: 44, height: 44)
        let power = IslandButton("power", size: 12, label: "Turn off TV", circle: true, target: helper, action: #selector(Helper.turnOffTV))
        power.frame = NSRect(x: W - pad - 30, y: yc + 7, width: 30, height: 30)
        let remove = IslandButton("xmark", size: 11, label: "Remove from island", circle: true, target: helper, action: #selector(Helper.dismiss))
        remove.frame = NSRect(x: pad, y: yc + 7, width: 30, height: 30)
        content.addSubview(remove)
        [back, play, fwd, power].forEach { content.addSubview($0!) }
    }

    func show(_ n: Now) {
        if let a = helper.currentArt(n) { artView.layer?.contents = a }
        appIcon.image = NSImage(contentsOfFile: "\(home)/icons/\(n.pkg).png") ?? NSApp.applicationIconImage
        appLabel.stringValue = helper.appName(n.pkg)
        tvLabel.stringValue = tvName
        titleLabel.stringValue = n.title
        subLabel.stringValue = n.subtitle
        stateLabel.stringValue = n.playing ? "Playing" : "Paused"
        play.set(n.playing ? "pause.fill" : "play.fill", size: 26)
        bar.isHidden = n.durMs <= 0
        remaining.isHidden = n.durMs <= 0
        bar.fraction = n.durMs > 0 ? CGFloat(n.posMs) / CGFloat(n.durMs) : 0
        elapsed.stringValue = clock(n.posMs)
        remaining.stringValue = "−" + clock(n.durMs - n.posMs)
        let mac = helper.macAction(n)
        openBtn.toolTip = mac.title
        openBtn.setAccessibilityLabel(mac.title)
        traktBtn.isHidden = helper.traktURL(n) == nil
    }

    func open(_ n: Now) {
        show(n)
        let full = NSRect(x: notch.midX - W / 2, y: notch.maxY - H, width: W, height: H)
        if !isVisible {
            setFrame(notch, display: false)
            content.alphaValue = 0
            orderFrontRegardless()
        }
        makeKey()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.42
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1) // fast out, long settle
            animator().setFrame(full, display: true)
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.3
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            content.animator().alphaValue = 1
        }
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
            escKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                if e.keyCode == 53 { self?.close(); return nil }
                return e
            }
        }
    }

    override var canBecomeKey: Bool { true }

    override func close() {
        guard isVisible else { return }
        [outsideClick, escKey].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        outsideClick = nil
        escKey = nil
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.24
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.6, 1)
            content.animator().alphaValue = 0
            animator().setFrame(notch, display: true)
        }, completionHandler: {
            self.orderOut(nil)
            NSApp.hide(nil)
        })
    }
}

selfTest()
let app = NSApplication.shared
app.setActivationPolicy(.accessory) // no Dock icon
let helper = Helper()
app.delegate = helper
app.run()
