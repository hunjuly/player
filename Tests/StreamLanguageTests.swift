// Build like PictureInPicturePlaybackTests.swift, substituting this file.
// Pass the path to ffmpeg to generate the test movies.
import AppKit

@main @MainActor
enum StreamLanguageTests {
    static func makeMovie(_ url: URL, audio: [String], subtitles: [String], srt: URL, ffmpeg: URL) throws {
        let process = Process()
        process.executableURL = ffmpeg
        var args = ["-loglevel", "error", "-f", "lavfi", "-i", "color=s=64x48:r=2:d=15",
                    "-f", "lavfi", "-i", "anullsrc=r=8000:cl=mono:d=15", "-i", srt.path, "-map", "0:v"]
        for (type, input, languages) in [("a", "1:a", audio), ("s", "2:s", subtitles)] {
            for (index, language) in languages.enumerated() {
                args += ["-map", input, "-metadata:s:\(type):\(index)", "language=" + language]
            }
        }
        process.arguments = args + ["-c:v", "mpeg4", "-c:a", "pcm_s16le", "-c:s", "srt", url.path]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
    }

    static func wait(_ message: String, until ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !ready() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.025)) }
        precondition(ready(), message)
    }

    static func main() throws {
        _ = NSApplication.shared
        let ffmpeg = URL(fileURLWithPath: CommandLine.arguments[1])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("01.mkv"), next = folder.appendingPathComponent("02.mkv")
        let missing = folder.appendingPathComponent("03.mkv"), korean = folder.appendingPathComponent("02.ko.srt")
        try "1\n00:00:00,000 --> 00:00:14,000\nTest\n".write(to: korean, atomically: true, encoding: .utf8)
        try FileManager.default.copyItem(at: korean, to: folder.appendingPathComponent("02.en.srt"))
        try makeMovie(first, audio: ["eng", "jpn", "und"], subtitles: ["eng", "kor"], srt: korean, ffmpeg: ffmpeg)
        try makeMovie(next, audio: ["jpn", "eng"], subtitles: ["kor", "eng"], srt: korean, ffmpeg: ffmpeg)
        try makeMovie(missing, audio: ["eng"], subtitles: ["deu"], srt: korean, ffmpeg: ffmpeg)
        let otherFolder = folder.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
        let other = otherFolder.appendingPathComponent("01.mkv")
        try FileManager.default.copyItem(at: first, to: other)

        let domain = "local.player.tests.streams." + folder.lastPathComponent
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        func makeSession() -> PlayerSession {
            PlayerSession(defaults: UserDefaults(suiteName: domain)!,
                          callMonitor: CallActivityMonitor(notificationName: domain))
        }
        var session = makeSession()
        precondition(session.defaultLanguage(for: .audio).isEmpty && session.defaultLanguage(for: .subtitle).isEmpty)
        session.setDefaultLanguage("ja", for: .audio)
        session.setDefaultLanguage("ko", for: .subtitle)
        session.start(opening: [first])
        defer { session.finish() }
        func selected(_ kind: StreamKind) -> MediaStream? { session.streams.first { $0.kind == kind && $0.selected } }
        func defaultsApplied() -> Bool {
            session.loaded && selected(.audio)?.language?.minimalIdentifier == "ja"
                && selected(.subtitle)?.language?.minimalIdentifier == "ko"
        }
        wait("Defaults set before opening a movie") { defaultsApplied() && session.clips.count == 3 }
        session.stepFile(1)
        wait("Reordered audio and matching external subtitle") {
            defaultsApplied() && selected(.subtitle)?.externalURL?.lastPathComponent == "02.ko.srt"
        }
        session.setDefaultLanguage("en", for: .subtitle)
        wait("Changing subtitle language during playback") {
            selected(.subtitle)?.externalURL?.lastPathComponent == "02.en.srt" && selected(.audio)?.id == 1
        }
        session.setDefaultLanguage("fr", for: .subtitle)
        wait("Missing language prefers an external subtitle") {
            selected(.subtitle)?.externalURL?.lastPathComponent == "02.ko.srt"
        }
        session.setDefaultLanguage("ko", for: .subtitle)
        session.stepFile(1)
        wait("Fallback tracks") { session.loaded && selected(.audio)?.language?.minimalIdentifier == "en"
            && selected(.subtitle)?.language?.minimalIdentifier == "de" }

        session.select(session.clips[0])
        wait("Fallback did not replace the defaults", until: defaultsApplied)
        session.selectStream(.audio, id: 1)
        session.selectStream(.subtitle, id: 1)
        session.stepFile(1)
        wait("Manual choices follow the current playlist") {
            selected(.audio)?.id == 2 && selected(.subtitle)?.externalURL?.lastPathComponent == "02.en.srt"
        }
        session.selectStream(.subtitle, id: -1)
        session.openMedia([first])
        wait("Opening an existing playlist item in Finder") {
            session.loaded && session.streams.count == 5 && selected(.audio)?.id == 1 && selected(.subtitle) == nil
        }
        session.toggleCaptions()
        precondition(selected(.subtitle)?.id == 1)
        session.selectStream(.subtitle, id: -1)
        session.openMedia([other])
        wait("New playlist restores both defaults", until: defaultsApplied)
        session.selectStream(.audio, id: 3)
        precondition(selected(.audio)?.id == 3)
        session.selectStream(.subtitle, id: -1)
        precondition(defaults.object(forKey: "streamOrdinal.audio") == nil && defaults.object(forKey: "streamDisabled.sub") == nil)
        session.finish()
        session = makeSession()
        session.start(opening: [first])
        wait("Only default languages survive a relaunch", until: defaultsApplied)
        session.setDefaultLanguage("", for: .audio)
        wait("Automatic audio leaves the subtitle preference alone") {
            selected(.audio)?.id == 1 && selected(.subtitle)?.id == 2
        }
        session.setDefaultLanguage("", for: .subtitle)
        wait("Automatic subtitle") { selected(.subtitle)?.id == 1 }
        print("Default languages, external subtitles, playlist overrides and relaunch tests passed.")
    }
}
