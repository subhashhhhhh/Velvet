import SwiftUI

/// YouTube's preview pictures for the seek bar: small frames at a fixed interval, laid out in
/// rows on a few image sheets.
nonisolated struct Storyboard: Sendable, Equatable {
    /// One frame's size in pixels.
    let tile: CGSize
    let columns: Int
    let rows: Int
    /// Seconds between two frames.
    let interval: Double
    let frameCount: Int
    let sheets: [URL]

    struct Frame: Equatable {
        let sheet: URL
        /// Where the frame is on its sheet, in pixels.
        let rect: CGRect
    }

    func frame(at time: Double) -> Frame? {
        guard time.isFinite, frameCount > 0 else { return nil }
        let index = Int(min(max(time / interval, 0), Double(frameCount - 1)))
        let perSheet = columns * rows
        guard sheets.indices.contains(index / perSheet) else { return nil }
        let cell = index % perSheet
        return Frame(sheet: sheets[index / perSheet],
                     rect: CGRect(x: CGFloat(cell % columns) * tile.width, y: CGFloat(cell / columns) * tile.height,
                                  width: tile.width, height: tile.height))
    }

    /// A full sheet's longest side, in pixels.
    var sheetPixels: Int { Int(max(tile.width * CGFloat(columns), tile.height * CGFloat(rows))) }
}

/// The two sizes the seek bar uses.
nonisolated struct Storyboards: Sendable, Equatable {
    /// The largest frames, on many sheets: each is loaded when the pointer gets there.
    let sharp: Storyboard
    /// Tiny frames on the fewest sheets, to show something until the sharp one arrives.
    let rough: Storyboard

    /// From the "storyboard" entries in yt-dlp's format list. Nil if the video has none.
    init?(ytdlp json: JSON) {
        let boards = json["formats"].array.compactMap(Self.board)
        guard let sharp = boards.max(by: { $0.tile.width * $0.tile.height < $1.tile.width * $1.tile.height }),
              let rough = boards.min(by: { ($0.sheets.count, $0.tile.width) < ($1.sheets.count, $1.tile.width) }) else { return nil }
        self.sharp = sharp
        self.rough = rough
    }

    private static func board(_ f: JSON) -> Storyboard? {
        guard f["format_note"].string == "storyboard",
              let width = f["width"].int, let height = f["height"].int, width > 0, height > 0,
              let columns = f["columns"].int, let rows = f["rows"].int, (1...100).contains(columns), (1...100).contains(rows),
              let fps = f["fps"].double, fps.isFinite, fps > 0 else { return nil }
        let fragments = f["fragments"].array
        let sheets = fragments.compactMap { $0["url"].string.flatMap { URL(string: $0) } }
        // A missing sheet would shift every frame after it.
        guard !sheets.isEmpty, sheets.count == fragments.count else { return nil }
        let frames = (fragments.compactMap { $0["duration"].double }.reduce(0, +) * fps).rounded()
        guard frames >= 1, frames <= Double(sheets.count * columns * rows) else { return nil }
        return Storyboard(tile: CGSize(width: width, height: height), columns: columns, rows: rows,
                          interval: 1 / fps, frameCount: Int(frames), sheets: sheets)
    }
}

/// The picture above the seek bar for the time under the pointer.
struct SeekPreview: View {
    let storyboards: Storyboards
    let time: Double

    private static let box = CGSize(width: 208, height: 117)

    var body: some View {
        let tile = storyboards.sharp.tile
        let scale = min(Self.box.width / tile.width, Self.box.height / tile.height)
        ZStack {
            Color.black
            StoryboardFrame(board: storyboards.rough, time: time)
            StoryboardFrame(board: storyboards.sharp, time: time)
        }
        .frame(width: tile.width * scale, height: tile.height * scale)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.3)) }
        .accessibilityHidden(true)
    }
}

/// One storyboard's frame for a time; empty until its sheet has loaded.
private struct StoryboardFrame: View {
    let board: Storyboard
    let time: Double
    @State private var loaded: (url: URL, image: CGImage)?

    var body: some View {
        let frame = board.frame(at: time)
        ZStack {
            if let frame, let loaded, loaded.url == frame.sheet, let picture = loaded.image.cropping(to: frame.rect) {
                Image(decorative: picture, scale: 1).resizable()
            }
        }
        .task(id: frame?.sheet) {
            guard let sheet = frame?.sheet, loaded?.url != sheet else { return }
            // A quick sweep along the bar passes many sheets; load only where it slows down.
            if board.sheets.count > 1 { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled,
                  let image = await ImagePipeline.shared.image(for: sheet, maxPixel: board.sheetPixels),
                  !Task.isCancelled else { return }
            loaded = (sheet, image)
        }
    }
}
