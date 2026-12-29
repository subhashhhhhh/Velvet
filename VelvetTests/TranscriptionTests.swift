import Testing
import Foundation
@testable import Velvet

@Suite struct AudioIndexTests {
    private func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(v >> ($0 * 8) & 0xff) } }

    /// "ftyp" (16 bytes) + "sidx" with fragments of the given byte sizes, 10 s each at 1000 ticks/s.
    private func file(_ sizes: [Int], version: Int = 0) -> Data {
        let wide = version == 0 ? 4 : 8
        var body = [UInt8(version), 0, 0, 0] + be(1, 4) + be(1000, 4) + be(0, wide) + be(0, wide) + be(0, 2) + be(sizes.count, 2)
        for s in sizes { body += be(s, 4) + be(10000, 4) + be(0x9000_0000, 4) }
        return Data(be(16, 4) + Array("ftypdashaaaa".utf8) + be(body.count + 8, 4) + Array("sidx".utf8) + body)
    }

    @Test(arguments: [0, 1]) func findsWhereEachFragmentIs(version: Int) throws {
        let data = file([500, 700], version: version)
        let index = try #require(AudioIndex(head: data + Data(count: 50)))
        let first = Int64(data.count)
        #expect(index.setup == data.prefix(16))
        #expect(index.fragments == [.init(start: 0, duration: 10, bytes: first..<(first + 500)),
                                    .init(start: 10, duration: 10, bytes: (first + 500)..<(first + 1200))])
    }

    @Test func brokenFilesGiveNoIndex() {
        #expect(AudioIndex(head: Data()) == nil)
        #expect(AudioIndex(head: file([500, 700]).dropLast(6)) == nil)
        #expect(AudioIndex(head: Data("not an mp4 file at all, only text".utf8)) == nil)
        #expect(AudioIndex(head: Data(count: 64)) == nil)
    }
}

@Suite struct TranscriptionPlanTests {
    private func fragments(_ n: Int) -> [AudioIndex.Fragment] {
        (0..<n).map { .init(start: Double($0) * 10, duration: 10, bytes: Int64($0)..<Int64($0 + 1)) }
    }

    @Test func startsWithAShortPieceWhereTheViewerIs() {
        #expect(TranscriptionPlan.next(done: [], fragments: fragments(100), position: 0) == 0..<3)
        #expect(TranscriptionPlan.next(done: [], fragments: fragments(100), position: 305) == 30..<33)
    }

    @Test func aSeekGoesFirst() {
        #expect(TranscriptionPlan.next(done: Set(0..<20), fragments: fragments(100), position: 700) == 70..<73)
    }

    @Test func neverDoesAFragmentTwiceAndFinishesTheVideo() {
        var done: Set<Int> = Set(40..<45)
        let all = fragments(100)
        var rounds = 0
        while let piece = TranscriptionPlan.next(done: done, fragments: all, position: 500), rounds < 100 {
            #expect(done.isDisjoint(with: piece))
            #expect(!piece.isEmpty && piece.upperBound <= 100)
            done.formUnion(piece)
            rounds += 1
        }
        #expect(done.count == 100)
    }

    @Test func staysOnlySoFarAheadInALongVideo() {
        let all = fragments(1000)
        #expect(TranscriptionPlan.next(done: Set(0..<120), fragments: all, position: 0) == nil)
        #expect(TranscriptionPlan.next(done: Set(0..<120), fragments: all, position: 60) != nil)
        #expect(TranscriptionPlan.next(done: [], fragments: [], position: 0) == nil)
    }
}

@Suite struct CaptionWriterTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> SpokenWord { .init(text: text, start: start, end: end) }

    @Test func linesBreakAtPausesAndSentences() {
        let cues = CaptionWriter.cues([w("Hello", 0, 0.4), w("there.", 0.4, 0.8), w("Later", 5, 5.5)])
        #expect(cues.map(\.text) == ["Hello there.", "Later"])
        let long = CaptionWriter.cues([w("This is a whole long sentence.", 0, 2), w("Next", 2, 2.4)])
        #expect(long.map(\.text) == ["This is a whole long sentence.", "Next"])
    }

    @Test func linesNeverOverlapOrGrowTooLong() {
        let words = (0..<200).map { w("word\($0)", Double($0) * 0.3, Double($0) * 0.3 + 0.3) }
        let cues = CaptionWriter.cues(words)
        #expect(cues.allSatisfy { $0.text.count <= CaptionWriter.longest })
        #expect(zip(cues, cues.dropFirst()).allSatisfy { $0.end <= $1.start })
        #expect(cues.map(\.text).joined(separator: " ") == words.map(\.text).joined(separator: " "))
    }

    @Test func aWordHeardByTwoPiecesShowsOnce() {
        let cues = CaptionWriter.cues([w("one", 0, 0.5), w("two", 0.5, 1), w("two", 0.55, 1.02), w("three", 1.02, 1.5)])
        #expect(cues.map(\.text) == ["one two three"])
        // Really said twice.
        #expect(CaptionWriter.cues([w("no", 0, 0.5), w("no", 0.5, 1)]).map(\.text) == ["no no"])
    }

    @Test func writesWebVTT() {
        #expect(CaptionWriter.vtt([w("A<b & c", 3661.5, 3662)]) == "WEBVTT\n\n01:01:01.500 --> 01:01:02.600\nA&lt;b &amp; c\n\n")
    }

    @Test func readsWordsOrElseSegments() {
        let both = J(#"{"words": [{"word": " Hi ", "start": 0.1, "end": 0.4}, {"word": "bad", "start": 2, "end": 1}], "segments": [{"text": "Hi", "start": 0, "end": 1}]}"#)
        #expect(TypeWhisper.words(in: both) == [w("Hi", 0.1, 0.4)])
        #expect(TypeWhisper.words(in: J(#"{"words": [], "segments": [{"text": "Hi you", "start": 0, "end": 1}]}"#)) == [w("Hi you", 0, 1)])
    }
}
