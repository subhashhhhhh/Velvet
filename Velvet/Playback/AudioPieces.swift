import Foundation

/// The index ("sidx") of YouTube's MP4 audio files: where each fragment (about 10 s) is, so one
/// part of the audio can be downloaded and decoded by itself.
nonisolated struct AudioIndex: Sendable, Equatable {
    struct Fragment: Sendable, Equatable {
        let start: Double
        let duration: Double
        let bytes: Range<Int64>
        var end: Double { start + duration }
    }

    /// The bytes before the index: the decoder setup that every piece needs in front of it.
    let setup: Data
    let fragments: [Fragment]

    /// Reads the start of the file. Nil if the index isn't (completely) in it.
    init?(head: Data) {
        let b = [UInt8](head)
        func number(_ at: Int, _ size: Int) -> Int64? {
            guard at >= 0, at + size <= b.count else { return nil }
            return b[at..<(at + size)].reduce(0) { $0 << 8 | Int64($1) }
        }
        var box = 0
        while true {
            guard let size = number(box, 4), size >= 8, box + 8 <= b.count else { return nil }
            if b[(box + 4)..<(box + 8)].elementsEqual(Array("sidx".utf8)) { break }
            guard size < Int64(b.count) else { return nil }
            box += Int(size)
        }
        guard let size = number(box, 4), let version = number(box + 8, 1),
              let scale = number(box + 16, 4), scale > 0 else { return nil }
        let wide = version == 0 ? 4 : 8
        guard let offset = number(box + 20 + wide, wide), offset >= 0, offset < 1 << 40,
              let count = number(box + 22 + wide * 2, 2), count > 0 else { return nil }
        var entry = box + 24 + wide * 2
        var position = Int64(box) + size + offset
        var time: Int64 = 0
        var list: [Fragment] = []
        for _ in 0..<count {
            // The top bit marks a link to another index, which YouTube's files don't have.
            guard let length = number(entry, 4), length > 0, length < 1 << 31, let ticks = number(entry + 4, 4) else { return nil }
            list.append(Fragment(start: Double(time) / Double(scale), duration: Double(ticks) / Double(scale),
                                 bytes: position..<(position + length)))
            position += length
            time += ticks
            entry += 12
        }
        setup = head.prefix(box)
        fragments = list
    }

    func fragment(at time: Double) -> Int {
        fragments.lastIndex { $0.start <= time } ?? 0
    }
}

/// Which part of the audio to transcribe next.
nonisolated enum TranscriptionPlan {
    /// Transcription stops this far ahead of the viewer, and goes on as they get closer: a
    /// three-hour video that is closed after ten minutes should not cost three hours of work.
    static let lookahead = 20 * 60.0

    /// The next fragments to do, or nil when there is nothing to do for now. A short piece where
    /// the viewer is (the captions show soonest), then longer ones (less work in total).
    static func next(done: Set<Int>, fragments: [AudioIndex.Fragment], position: Double) -> Range<Int>? {
        let here = fragments.lastIndex { $0.start <= position } ?? 0
        guard !fragments.isEmpty else { return nil }
        let limit = fragments[here].start + lookahead
        func piece(from start: Int, to end: Int, longest: Int) -> Range<Int> {
            var stop = start + 1
            while stop < end, stop - start < longest, !done.contains(stop) { stop += 1 }
            return start..<stop
        }
        if let first = (here..<fragments.count).first(where: { !done.contains($0) }), fragments[first].start < limit {
            return piece(from: first, to: fragments.count, longest: first <= here + 1 ? 3 : first <= here + 6 ? 6 : 12)
        }
        // All done ahead: fill what was skipped before this point, nearest first.
        guard let last = (0..<here).last(where: { !done.contains($0) }), fragments[here].start - fragments[last].start < lookahead else { return nil }
        var start = last
        while start > 0, last - start < 11, !done.contains(start - 1) { start -= 1 }
        return start..<(last + 1)
    }
}

/// One spoken word (or, from an engine without word times, a sentence).
nonisolated struct SpokenWord: Codable, Sendable, Equatable {
    var text: String
    var start: Double
    var end: Double
}

/// Turns words into caption lines.
nonisolated enum CaptionWriter {
    /// About two lines at Velvet's caption size.
    static let longest = 80

    static func cues(_ words: [SpokenWord]) -> [SpokenWord] {
        var cues: [SpokenWord] = []
        for word in words where !word.text.isEmpty {
            // The same word heard by both pieces where they meet.
            if let last = cues.last, word.start < last.end - 0.02,
               last.text == word.text || last.text.hasSuffix(" " + word.text) { continue }
            if let last = cues.last, word.start - last.end < 0.8, word.end - last.start < 6,
               last.text.count + word.text.count < longest,
               !(last.text.count > 24 && last.text.last.map { ".?!".contains($0) } == true) {
                cues[cues.count - 1].text += " " + word.text
                cues[cues.count - 1].end = max(last.end, word.end)
            } else {
                cues.append(word)
            }
        }
        // Leave each line up a little longer, but never over the next one.
        for i in cues.indices {
            let next = i + 1 < cues.count ? cues[i + 1].start : .infinity
            cues[i].end = max(cues[i].start + 0.1, min(cues[i].end + 0.6, next))
        }
        return cues
    }

    static func vtt(_ words: [SpokenWord]) -> String {
        cues(words).reduce(into: "WEBVTT\n\n") { out, cue in
            let text = cue.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: "-->", with: "→").replacingOccurrences(of: "\n", with: " ")
            out += "\(stamp(cue.start)) --> \(stamp(cue.end))\n\(text)\n\n"
        }
    }

    private static func stamp(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }
}
