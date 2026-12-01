import Foundation
@testable import Velvet

/// Parses a JSON literal. The fixtures in these tests are written by hand from the shapes the
/// parsers read; they are not captured YouTube responses.
func J(_ text: String) -> JSON {
    try! JSON(data: Data(text.utf8))
}

func format(
    _ id: String, tier: Int? = nil, width: Int? = nil, height: Int? = nil, fps: Double? = nil,
    vcodec: String? = "avc1.640028", acodec: String? = "none", bitrate: Double? = nil,
    proto: String = "https", audioClass: Int = 0, isDefaultAudio: Bool = false, isDRC: Bool = false,
    availableAt: Date? = nil
) -> StreamFormat {
    StreamFormat(
        id: id, url: URL(string: "https://example.com/\(id)")!, ext: nil, protocolName: proto,
        width: width, height: height ?? tier, qualityLabel: tier, audioClass: audioClass, fps: fps,
        vcodec: vcodec, acodec: acodec, bitrate: bitrate, language: nil,
        isDefaultAudio: isDefaultAudio, isDRC: isDRC, httpHeaders: [:], availableAt: availableAt
    )
}

func audio(_ id: String, codec: String = "opus", bitrate: Double? = nil, audioClass: Int = 0,
           isDefault: Bool = false, isDRC: Bool = false) -> StreamFormat {
    format(id, vcodec: "none", acodec: codec, bitrate: bitrate, audioClass: audioClass,
           isDefaultAudio: isDefault, isDRC: isDRC)
}

func streams(_ formats: [StreamFormat], isLive: Bool = false) -> StreamInfo {
    StreamInfo(videoId: "v", title: "t", channel: nil, duration: nil, isLive: isLive,
               formats: formats, expires: .distantFuture)
}
