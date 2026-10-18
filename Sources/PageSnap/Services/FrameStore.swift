import CoreGraphics
import Foundation
import PageSnapCore

/// 세션 메타데이터 (session.json).
struct SessionMetadata: Codable {
    var createdAt: Date
    var displayName: String
    var scale: Double
    var pixelWidth: Int
    var pixelHeight: Int
    var suggestedTitle: String?
}

/// 캡처 이미지를 세션 폴더에 무손실 PNG로 보관한다.
/// 경로: ~/Library/Caches/PageSnap/session-yyyyMMdd-HHmmss/0001.png
@MainActor
final class FrameStore {
    let directory: URL
    private(set) var frames: [URL] = []
    private(set) var metadata: SessionMetadata

    private static let metadataFileName = "session.json"

    static var rootDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("PageSnap", isDirectory: true)
    }

    /// 새 세션 폴더를 만든다.
    init(metadata: SessionMetadata) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var dir = Self.rootDirectory.appendingPathComponent("session-\(formatter.string(from: metadata.createdAt))", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: dir.path) {
            dir = Self.rootDirectory.appendingPathComponent("session-\(formatter.string(from: metadata.createdAt))-\(n)", isDirectory: true)
            n += 1
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.directory = dir
        self.metadata = metadata
        try writeMetadata()
    }

    /// 기존 세션 폴더를 연다 (복구용).
    private init(existing directory: URL, metadata: SessionMetadata) {
        self.directory = directory
        self.metadata = metadata
        self.frames = Self.listFrames(in: directory)
    }

    var count: Int { frames.count }

    /// PNG 인코딩·쓰기는 백그라운드에서 수행한다.
    func save(_ image: CGImage) async throws -> URL {
        let url = directory.appendingPathComponent(FileNaming.frameFileName(index: frames.count + 1))
        try await Task.detached(priority: .userInitiated) {
            try ImageCodec.writePNG(image, to: url)
        }.value
        frames.append(url)
        return url
    }

    func updateSuggestedTitle(_ title: String?) {
        metadata.suggestedTitle = title
        try? writeMetadata()
    }

    func updateMetadata(_ change: (inout SessionMetadata) -> Void) {
        change(&metadata)
        try? writeMetadata()
    }

    /// 다른 곳(PDF 가져오기)에서 폴더에 직접 쓴 프레임 파일을 다시 읽는다.
    func reloadFromDisk() {
        frames = Self.listFrames(in: directory)
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
        frames = []
    }

    private func writeMetadata() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(metadata)
        try data.write(to: directory.appendingPathComponent(Self.metadataFileName), options: .atomic)
    }

    private static func listFrames(in directory: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return items
            .compactMap { url -> (Int, URL)? in
                guard let i = FileNaming.frameIndex(fromFileName: url.lastPathComponent) else { return nil }
                return (i, url)
            }
            .sorted { $0.0 < $1.0 }
            .map(\.1)
    }

    /// 이전 실행에서 남은 세션. 프레임이 없는 폴더는 정리한다.
    static func leftoverSessions() -> [FrameStore] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [FrameStore] = []
        for dir in dirs where dir.lastPathComponent.hasPrefix("session-") {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(metadataFileName)),
                  let meta = try? decoder.decode(SessionMetadata.self, from: data) else {
                try? fm.removeItem(at: dir)
                continue
            }
            let store = FrameStore(existing: dir, metadata: meta)
            if store.frames.isEmpty {
                store.deleteAll()
            } else {
                result.append(store)
            }
        }
        return result.sorted { $0.metadata.createdAt < $1.metadata.createdAt }
    }
}
