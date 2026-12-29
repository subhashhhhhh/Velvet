import Testing
import Foundation
import CoreGraphics
@testable import Velvet

@Suite struct StoryboardTests {
    /// 23 frames, 10 s apart: two full 3×3 sheets and one with 5 frames, plus a tiny 1-sheet board.
    private let dump = J(#"""
    {"id": "v", "formats": [
      {"format_id": "sb1", "format_note": "storyboard", "width": 48, "height": 27, "columns": 10, "rows": 10, "fps": 0.1,
       "fragments": [{"url": "https://i/rough.jpg", "duration": 230}]},
      {"format_id": "sb0", "format_note": "storyboard", "width": 320, "height": 180, "columns": 3, "rows": 3, "fps": 0.1,
       "fragments": [{"url": "https://i/0.jpg", "duration": 90}, {"url": "https://i/1.jpg", "duration": 90}, {"url": "https://i/2.jpg", "duration": 50}]},
      {"format_id": "251", "format_note": "medium", "url": "https://example.com/a", "acodec": "opus", "vcodec": "none"}]}
    """#)

    @Test func picksTheLargestFramesAndTheFewestSheets() throws {
        let boards = try #require(Storyboards(ytdlp: dump))
        #expect(boards.sharp.tile == CGSize(width: 320, height: 180))
        #expect(boards.sharp.frameCount == 23)
        #expect(boards.rough.sheets.count == 1)
    }

    @Test func aTimeGivesTheFrameShownThen() throws {
        let sharp = try #require(Storyboards(ytdlp: dump)).sharp
        func rect(_ x: Double, _ y: Double) -> CGRect { CGRect(x: x, y: y, width: 320, height: 180) }
        #expect(sharp.frame(at: 0) == .init(sheet: URL(string: "https://i/0.jpg")!, rect: rect(0, 0)))
        #expect(sharp.frame(at: 45) == .init(sheet: URL(string: "https://i/0.jpg")!, rect: rect(320, 180)))
        #expect(sharp.frame(at: 95) == .init(sheet: URL(string: "https://i/1.jpg")!, rect: rect(0, 0)))
    }

    @Test func timesOutsideTheVideoUseTheFirstAndLastFrames() throws {
        let sharp = try #require(Storyboards(ytdlp: dump)).sharp
        #expect(sharp.frame(at: -5) == sharp.frame(at: 0))
        #expect(sharp.frame(at: 9999) == sharp.frame(at: 225))
        #expect(sharp.frame(at: 9999)?.rect.origin == CGPoint(x: 320, y: 180))
        #expect(sharp.frame(at: .nan) == nil)
    }

    @Test func videosWithoutUsableStoryboardsHaveNone() {
        #expect(Storyboards(ytdlp: J(#"{"formats": []}"#)) == nil)
        #expect(Storyboards(ytdlp: J(#"{"formats": [{"format_note": "storyboard", "width": 48, "height": 27, "columns": 0, "rows": 10, "fps": 0.1, "fragments": [{"url": "https://i/0.jpg", "duration": 10}]}]}"#)) == nil)
        #expect(Storyboards(ytdlp: J(#"{"formats": [{"format_note": "storyboard", "width": 48, "height": 27, "columns": 10, "rows": 10, "fps": 0, "fragments": [{"url": "https://i/0.jpg", "duration": 10}]}]}"#)) == nil)
    }

    @Test func liveStreamsHaveNoPreviews() throws {
        guard case .object(var live) = dump else { return }
        live["is_live"] = .bool(true)
        #expect(try #require(StreamInfo(ytdlp: .object(live))).storyboards == nil)
        #expect(try #require(StreamInfo(ytdlp: dump)).storyboards != nil)
    }
}
