import Foundation
import UIKit

final class StorageManager: ObservableObject {
    @Published var externalFolderURL: URL?
    @Published var externalFolderName: String = "Select USB / Folder"
    @Published var freeBytes: Int64 = -1
    @Published var isExternalReady: Bool = false
    @Published var warningMessage: String?

    private let bookmarkKey = "direct_usb_cam_folder_bookmark"
    private var accessingSecurityScope = false

    init() {
        restoreBookmark()
    }

    deinit {
        if accessingSecurityScope {
            externalFolderURL?.stopAccessingSecurityScopedResource()
        }
    }

    func restoreBookmark() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            refreshSpace(mode: .device)
            return
        }
        var stale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            setExternalFolder(url, persist: stale)
        } catch {
            warningMessage = "Saved USB folder unavailable — please select again."
            isExternalReady = false
        }
    }

    func setExternalFolder(_ url: URL, persist: Bool = true) {
        if accessingSecurityScope {
            externalFolderURL?.stopAccessingSecurityScopedResource()
            accessingSecurityScope = false
        }
        accessingSecurityScope = url.startAccessingSecurityScopedResource()
        externalFolderURL = url
        externalFolderName = url.lastPathComponent.isEmpty ? "USB Drive" : url.lastPathComponent
        isExternalReady = FileManager.default.isWritableFile(atPath: url.path)
        warningMessage = isExternalReady ? nil : "Folder disconnected or read-only."

        if persist {
            if let data = try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                UserDefaults.standard.set(data, forKey: bookmarkKey)
            }
        }
        refreshSpace(mode: .externalUSB)
    }

    func deviceClipsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("DirectUSBCam", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func activeDirectory(for mode: StorageMode) -> URL? {
        switch mode {
        case .externalUSB:
            guard let url = externalFolderURL else { return nil }
            let ok = FileManager.default.fileExists(atPath: url.path) &&
                FileManager.default.isWritableFile(atPath: url.path)
            isExternalReady = ok
            warningMessage = ok ? nil : "USB drive disconnected or read-only."
            return ok ? url : nil
        case .device:
            return deviceClipsDirectory()
        }
    }

    func refreshSpace(mode: StorageMode) {
        guard let dir = activeDirectory(for: mode) else {
            freeBytes = -1
            return
        }
        let values = try? dir.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            freeBytes = important
        } else if let basic = values?.volumeAvailableCapacity {
            freeBytes = Int64(basic)
        } else {
            freeBytes = -1
        }
    }

    func newSessionTimestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }

    func makeOutputURL(mode: StorageMode, prefix: String, timestamp: String, part: Int) throws -> URL {
        guard let dir = activeDirectory(for: mode) else {
            throw NSError(
                domain: "DirectUSBCam",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: mode == .externalUSB ? "Please select a connected USB drive folder first." : "Device storage unavailable."]
            )
        }
        let cleanPrefix = prefix
            .filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let safePrefix = cleanPrefix.isEmpty ? "VID" : cleanPrefix
        let filename = part <= 1
            ? "\(safePrefix)_\(timestamp).mp4"
            : String(format: "%@_%@_p%02d.mp4", safePrefix, timestamp, part)
        return dir.appendingPathComponent(filename)
    }

    func listClips(mode: StorageMode) -> [RecordedClip] {
        guard let dir = activeDirectory(for: mode) else { return [] }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let isUSB = (mode == .externalUSB)
        return items.compactMap { url -> RecordedClip? in
            let ext = url.pathExtension.lowercased()
            guard ["mp4", "mov", "m4v"].contains(ext) else { return nil }
            let vals = try? url.resourceValues(forKeys: Set(keys))
            guard vals?.isRegularFile == true else { return nil }
            return RecordedClip(
                id: url,
                url: url,
                displayName: url.lastPathComponent,
                sizeBytes: Int64(vals?.fileSize ?? 0),
                modifiedDate: vals?.contentModificationDate ?? .distantPast,
                isExternalUSB: isUSB
            )
        }
        .sorted { $0.modifiedDate > $1.modifiedDate }
    }
}
