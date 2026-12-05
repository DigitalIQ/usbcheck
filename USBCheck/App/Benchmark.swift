import Foundation
import Observation

struct Volume: Identifiable, Equatable {
    var id: URL { url }
    var url: URL
    var name: String
    var free: Int64
    var total: Int64
    var format: String
}

struct BenchResult: Equatable {
    var date: Date
    var writeMBs: Double
    var readMBs: Double
    var sizeMB: Int

    var best: Double { max(writeMBs, readMBs) }

    /// Welche Verbindung passt zu diesem Tempo.
    var matches: String {
        switch best {
        case ..<45: "USB 2.0 (Grenze ca. 40 MB/s)"
        case ..<460: "USB 3.2 Gen 1 (Grenze ca. 450 MB/s)"
        case ..<1100: "USB 3.2 Gen 2 (Grenze ca. 1000 MB/s)"
        case ..<2100: "USB 3.2 Gen 2x2 (Grenze ca. 2000 MB/s)"
        default: "USB4 oder Thunderbolt"
        }
    }

    var rating: Rating { best < 45 ? .bad : (best < 460 ? .check : .ok) }
}

@MainActor
@Observable
final class BenchModel {
    var volumes: [Volume] = []
    var running: URL?
    var phase = ""
    var progress = 0.0
    var results: [URL: BenchResult] = [:]
    var error: String?

    func reloadVolumes() {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeIsReadOnlyKey,
                                      .volumeAvailableCapacityKey, .volumeTotalCapacityKey, .volumeLocalizedFormatDescriptionKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let list = urls.compactMap { u -> Volume? in
            guard let v = try? u.resourceValues(forKeys: Set(keys)),
                  v.volumeIsLocal == true, v.volumeIsInternal == false, v.volumeIsReadOnly != true,
                  u.path != "/" else { return nil }
            return Volume(url: u, name: v.volumeName ?? u.lastPathComponent,
                          free: Int64(v.volumeAvailableCapacity ?? 0), total: Int64(v.volumeTotalCapacity ?? 0),
                          format: v.volumeLocalizedFormatDescription ?? "")
        }
        if list != volumes { volumes = list }
    }

    func run(_ volume: Volume, sizeMB: Int = 1024) {
        guard running == nil else { return }
        guard volume.free > Int64(sizeMB + 256) * 1_048_576 else {
            error = "Zu wenig freier Platz auf \(volume.name)."
            return
        }
        error = nil
        running = volume.url
        progress = 0
        phase = "Schreiben"
        let url = volume.url
        Task.detached(priority: .userInitiated) {
            do {
                let r = try await Self.measure(at: url, sizeMB: sizeMB) { phase, p in
                    Task { @MainActor in
                        self.phase = phase
                        self.progress = p
                    }
                }
                await MainActor.run {
                    self.results[url] = r
                    self.running = nil
                }
            } catch {
                await MainActor.run {
                    self.error = "Test fehlgeschlagen: \(error.localizedDescription)"
                    self.running = nil
                }
            }
        }
    }

    nonisolated static func measure(at dir: URL, sizeMB: Int, progress: @escaping (String, Double) -> Void) async throws -> BenchResult {
        let file = dir.appendingPathComponent(".usbcheck-test.tmp").path
        defer { unlink(file) }
        let block = 8 * 1_048_576
        let total = sizeMB * 1_048_576
        var buf = [UInt8](repeating: 0, count: block)
        for i in stride(from: 0, to: block, by: 8) { buf[i] = UInt8(truncatingIfNeeded: i &* 2654435761 >> 7) }

        var fd = open(file, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard fd >= 0 else { throw POSIXError(.EACCES) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var t = Date()
        var n = 0
        while n < total {
            let w = buf.withUnsafeBytes { write(fd, $0.baseAddress, block) }
            if w <= 0 { close(fd); throw POSIXError(.EIO) }
            n += w
            progress("Schreiben", Double(n) / Double(total) * 0.5)
        }
        fsync(fd)
        close(fd)
        let writeMBs = Double(total) / Date().timeIntervalSince(t) / 1_000_000

        fd = open(file, O_RDONLY)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        _ = fcntl(fd, F_NOCACHE, 1)
        t = Date()
        n = 0
        while true {
            let r = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, block) }
            if r <= 0 { break }
            n += r
            progress("Lesen", 0.5 + Double(n) / Double(total) * 0.5)
        }
        close(fd)
        let readMBs = Double(n) / Date().timeIntervalSince(t) / 1_000_000
        return BenchResult(date: .now, writeMBs: writeMBs, readMBs: readMBs, sizeMB: sizeMB)
    }
}
