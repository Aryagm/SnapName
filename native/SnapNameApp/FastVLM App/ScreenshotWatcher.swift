import Foundation

final class ScreenshotWatcher {
    let directoryURL: URL
    var statusHandler: ((String) -> Void)?

    private let queue = DispatchQueue(label: "app.snapname.screenshot-watcher")
    private let service = FastVLMService()
    private var timer: DispatchSourceTimer?
    private var knownPaths = Set<String>()
    private var processingPaths = Set<String>()

    init(directoryURL: URL = ScreenshotWatcher.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
    }

    private static func defaultDirectoryURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["SNAPNAME_SCREENSHOTS_DIR"],
           !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }

        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("Screenshots", isDirectory: true)
    }

    func start() {
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
                self.knownPaths = Set(self.screenshotCandidates().map(\.path))
                self.startTimer()
                self.report("Watching Screenshots")
            } catch {
                self.report("Failed to watch screenshots")
                SnapNameLog.write("watch setup failed: \(error)")
            }
        }
    }

    func stop() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.processingPaths.removeAll()
        }
    }

    private func startTimer() {
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + 1, repeating: 1)
        source.setEventHandler { [weak self] in
            self?.scan()
        }
        timer = source
        source.resume()
    }

    private func scan() {
        for url in screenshotCandidates() {
            let path = url.path
            guard !knownPaths.contains(path), !processingPaths.contains(path) else {
                continue
            }

            knownPaths.insert(path)
            processingPaths.insert(path)

            Task {
                await self.process(url)
            }
        }
    }

    private func screenshotCandidates() -> [URL] {
        let extensions = Set(["png", "jpg", "jpeg", "heic", "tif", "tiff"])
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )) ?? []

        return urls.filter { url in
            url.lastPathComponent.hasPrefix("Screenshot ")
                && extensions.contains(url.pathExtension.lowercased())
        }
    }

    private func process(_ url: URL) async {
        defer {
            queue.async {
                self.processingPaths.remove(url.path)
            }
        }

        guard await waitUntilStable(url) else {
            report("Skipped unstable screenshot")
            SnapNameLog.write("skipped unstable screenshot: \(url.path)")
            return
        }

        do {
            report("Renaming screenshot...")
            let rawLabel = try await service.filenameLabel(for: url)
            let slug = FileNamer.slug(from: rawLabel)
            let description = try await service.metadataDescription(for: url)
            let target = FileNamer.uniqueURL(
                for: slug,
                fileExtension: url.pathExtension,
                in: url.deletingLastPathComponent()
            )

            try FileManager.default.moveItem(at: url, to: target)
            try MetadataWriter.write(description: description, title: slug, to: target)

            report("Renamed \(target.lastPathComponent)")
            SnapNameLog.write("renamed: \(url.lastPathComponent) -> \(target.lastPathComponent)")
        } catch {
            report("Rename failed")
            SnapNameLog.write("failed: \(url.path): \(error)")
        }
    }

    private func waitUntilStable(_ url: URL) async -> Bool {
        var previousSize: Int?
        var previousModified: Date?
        var stableChecks = 0

        for _ in 0..<30 {
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                if values.fileSize == previousSize, values.contentModificationDate == previousModified {
                    stableChecks += 1
                    if stableChecks >= 2 {
                        return true
                    }
                } else {
                    stableChecks = 0
                    previousSize = values.fileSize
                    previousModified = values.contentModificationDate
                }
            } catch {
                stableChecks = 0
            }

            try? await Task.sleep(nanoseconds: 500_000_000)
        }

        return false
    }

    private func report(_ message: String) {
        SnapNameLog.write(message)
        DispatchQueue.main.async {
            self.statusHandler?(message)
        }
    }
}

extension ScreenshotWatcher: @unchecked Sendable {}
