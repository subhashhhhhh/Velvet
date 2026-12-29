import Foundation
import OSLog

/// Makes captions for a video whose captions YouTube doesn't give. It downloads the smallest
/// audio track in pieces, starting where the viewer is, and TypeWhisper turns them into text.
/// What is done is kept in the caches folder, so opening the video again continues from there.
nonisolated final class CaptionTranscriber: Sendable {
    private struct Saved: Codable {
        var done: Set<Int> = []
        var words: [SpokenWord] = []
        /// The whole video is done.
        var complete = false
    }

    private let videoId: String
    private let audio: StreamFormat
    private let log = Logger(subsystem: "com.subhash.Velvet", category: "Transcribe")

    /// Nil if the video has no audio that can be read in pieces (live streams, downloads).
    init?(info: StreamInfo) {
        guard let audio = Self.audio(in: info) else { return nil }
        videoId = info.videoId
        self.audio = audio
    }

    /// The smallest MP4 audio track in the language that plays.
    static func audio(in info: StreamInfo) -> StreamFormat? {
        guard !info.isLive, let playing = info.bestAudio() else { return nil }
        return info.formats.filter {
            $0.hasAudio && !$0.hasVideo && !$0.isHLS && !$0.url.isFileURL && $0.ext == "m4a" && !$0.isDRC
                && $0.language == playing.language && $0.isDefaultAudio == playing.isDefaultAudio
        }.min { ($0.bitrate ?? .infinity) < ($1.bitrate ?? .infinity) }
    }

    /// Works until cancelled or finished. `show` gets the caption file each time it has more.
    @concurrent func run(position: @escaping @MainActor () -> Double, show: @escaping @MainActor (URL) -> Void) async throws {
        try? FileManager.default.createDirectory(at: CaptionLoader.directory, withIntermediateDirectories: true)
        let store = CaptionLoader.directory.appending(path: "\(videoId)-transcribed.json")
        let file = CaptionLoader.directory.appending(path: "\(videoId)-transcribed.vtt")
        var saved = (try? Data(contentsOf: store)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        if !saved.words.isEmpty {
            try Data(CaptionWriter.vtt(saved.words).utf8).write(to: file, options: .atomic)
            await show(file)
        }
        if saved.complete { return } // no need to open TypeWhisper

        // Together: the index takes a moment to download, and TypeWhisper may have to open.
        async let started: Void = TypeWhisper.start()
        // 64 KB holds the index of about 14 hours.
        guard let index = AudioIndex(head: try await download(0..<65536)) else {
            throw TypeWhisper.Failure.refused("this video's audio can't be read in parts.")
        }
        try await started
        let fragments = index.fragments
        while saved.done.count < fragments.count {
            try Task.checkCancellation()
            guard let piece = TranscriptionPlan.next(done: saved.done, fragments: fragments, position: await position()) else {
                try await Task.sleep(for: .seconds(2)) // far enough ahead
                continue
            }
            let start = ContinuousClock.now
            // One more fragment on each side, so no word is cut in half where pieces meet.
            let wide = max(0, piece.lowerBound - 1)..<min(fragments.count, piece.upperBound + 1)
            let sound = try await download(fragments[wide.lowerBound].bytes.lowerBound..<fragments[wide.upperBound - 1].bytes.upperBound)
            let downloaded = ContinuousClock.now
            let offset = fragments[wide.lowerBound].start
            let from = piece.lowerBound == 0 ? 0 : fragments[piece.lowerBound].start
            let to = piece.upperBound == fragments.count ? .infinity : fragments[piece.upperBound].start
            let heard = try await TypeWhisper.transcribe(index.setup + sound)
                .map { SpokenWord(text: $0.text, start: $0.start + offset, end: $0.end + offset) }
                .filter { ($0.start + $0.end) / 2 >= from && ($0.start + $0.end) / 2 < to }
            try Task.checkCancellation()
            saved.words = (saved.words + heard).sorted { $0.start < $1.start }
            saved.done.formUnion(piece)
            saved.complete = saved.done.count == fragments.count
            try Data(CaptionWriter.vtt(saved.words).utf8).write(to: file, options: .atomic)
            try JSONEncoder().encode(saved).write(to: store, options: .atomic)
            await show(file)
            log.info("Transcribed \(Int(from))s + \(Int(fragments[piece.upperBound - 1].end - from))s: \(heard.count) words, download \(downloaded - start, privacy: .public), text \(ContinuousClock.now - downloaded, privacy: .public)")
        }
        log.info("Transcription of \(self.videoId, privacy: .public) is complete")
    }

    private func download(_ range: Range<Int64>) async throws -> Data {
        var request = URLRequest(url: audio.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        for (name, value) in audio.httpHeaders { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        var attempt = 0
        while true {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 206 { return data }
            // YouTube refuses good links for a moment now and then (see MPVPlayer).
            attempt += 1
            guard status == 403, attempt < 4 else { throw CaptionError.http(status) }
            try await Task.sleep(for: .seconds(attempt))
        }
    }
}
