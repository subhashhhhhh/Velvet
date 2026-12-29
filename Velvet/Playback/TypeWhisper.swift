import AppKit

/// The TypeWhisper app's local API: speech to text on this Mac. The audio goes only to
/// 127.0.0.1. TypeWhisper writes its port and token to a file while its server runs.
nonisolated enum TypeWhisper {
    static let bundleID = "com.typewhisper.mac"
    /// Fast (about 100 times real time on an M1) and gives the time of each word.
    static let engine = "parakeet", model = "parakeet-ultra"

    enum Failure: LocalizedError, Equatable {
        case notInstalled, serverOff, refused(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled: "TypeWhisper isn't installed, so Velvet can't make captions."
            case .serverOff: "Turn on the API server in TypeWhisper (Settings › Advanced) to make captions."
            case .refused(let reason): "TypeWhisper couldn't make captions: \(reason)"
            }
        }
    }

    private struct Server: Decodable { let token: String; let port: Int? }

    private static var server: Server? {
        let file = URL.applicationSupportDirectory.appending(path: "TypeWhisper/api-discovery.json")
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Server.self, from: $0) }
    }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.connectionProxyDictionary = [:] // never send the audio or the token to a proxy
        cfg.timeoutIntervalForRequest = 300 // the first use can download the model
        return URLSession(configuration: cfg)
    }()

    @MainActor static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// Opens TypeWhisper in the background if it isn't running, and waits for its server.
    @MainActor static func start() async throws {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        if running, server != nil { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { throw Failure.notInstalled }
        if !running {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            options.addsToRecentItems = false
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: options)
        }
        for _ in 0..<60 {
            if server != nil { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw Failure.serverOff
    }

    /// The words in `audio` (an MP4 file), with times from its start.
    @concurrent static func transcribe(_ audio: Data) async throws -> [SpokenWord] {
        guard let server else { throw Failure.serverOff }
        let boundary = "velvet-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in [("engine", engine), ("model", model), ("response_format", "verbose_json"),
                              ("timestamp_granularities[]", "word"), ("apply_corrections", "false")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        // await_download: also waits while TypeWhisper loads a model that is on disk.
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(server.port ?? 8978)/v1/transcribe?await_download=1")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(server.token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.upload(for: request, from: body) }
        catch let error as URLError where error.code == .cannotConnectToHost { throw Failure.serverOff }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSON(data: data)
        guard status == 200, let json else {
            throw Failure.refused(json?["error"]["message"].string ?? "HTTP \(status)")
        }
        return words(in: json)
    }

    static func words(in json: JSON) -> [SpokenWord] {
        func list(_ key: String, _ text: String) -> [SpokenWord] {
            json[key].array.compactMap { w in
                guard let t = w[text].string?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
                      let start = w["start"].double, let end = w["end"].double,
                      start.isFinite, end.isFinite, start >= 0, end >= start else { return nil }
                return SpokenWord(text: t, start: start, end: end)
            }
        }
        let words = list("words", "word")
        return words.isEmpty ? list("segments", "text") : words
    }
}
