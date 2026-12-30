import Foundation
import AVFoundation

enum StorageMode: String, CaseIterable, Codable, Identifiable {
    case externalUSB
    case device

    var id: String { rawValue }
    var title: String {
        switch self {
        case .externalUSB: return "USB / Files"
        case .device: return "Device Storage"
        }
    }
}

enum VideoCodecOption: String, CaseIterable, Codable, Identifiable {
    case h264
    case hevc

    var id: String { rawValue }
    var label: String {
        switch self {
        case .h264: return "H.264 (AVC)"
        case .hevc: return "H.265 (HEVC)"
        }
    }
    var shortLabel: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        }
    }
    var avCodec: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        }
    }
}

enum VideoResolutionOption: String, CaseIterable, Codable, Identifiable {
    case hd720
    case hd1080
    case uhd4k

    var id: String { rawValue }
    var label: String {
        switch self {
        case .hd720: return "720p"
        case .hd1080: return "1080p"
        case .uhd4k: return "4K"
        }
    }
    var width: Int {
        switch self {
        case .hd720: return 1280
        case .hd1080: return 1920
        case .uhd4k: return 3840
        }
    }
    var height: Int {
        switch self {
        case .hd720: return 720
        case .hd1080: return 1080
        case .uhd4k: return 2160
        }
    }
}

enum AutoSplitOption: String, CaseIterable, Codable, Identifiable {
    case off
    case gb2
    case gb3_5
    case gb3_9

    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off (exFAT / APFS)"
        case .gb2: return "2 GB"
        case .gb3_5: return "3.5 GB (FAT32 Safe)"
        case .gb3_9: return "3.9 GB (FAT32 Max)"
        }
    }
    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .gb2: return "2 GB"
        case .gb3_5: return "3.5 GB"
        case .gb3_9: return "3.9 GB"
        }
    }
    var bytes: Int64 {
        switch self {
        case .off: return 0
        case .gb2: return 2 * 1024 * 1024 * 1024
        case .gb3_5: return 3_500 * 1024 * 1024
        case .gb3_9: return 3_900 * 1024 * 1024
        }
    }
}

enum GridMode: String, CaseIterable, Codable, Identifiable {
    case off
    case thirds
    case crosshair
    case cinema

    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .thirds: return "3×3"
        case .crosshair: return "Cross"
        case .cinema: return "2.39:1"
        }
    }
}

enum WhiteBalanceMode: String, CaseIterable, Identifiable {
    case auto = "AWB"
    case daylight = "Day"
    case cloudy = "Cloud"
    case tungsten = "Tung"
    case fluorescent = "Fluor"
    case shade = "Shade"
    case manual = "K"

    var id: String { rawValue }
    var kelvinHint: Float {
        switch self {
        case .auto: return 5500
        case .daylight: return 5600
        case .cloudy: return 6500
        case .tungsten: return 3200
        case .fluorescent: return 4000
        case .shade: return 7500
        case .manual: return 5500
        }
    }
}

struct CameraLensOption: Identifiable, Equatable {
    let id: String
    let chipLabel: String
    let fullLabel: String
    let position: AVCaptureDevice.Position
    let isExternal: Bool
    let hasTorch: Bool
    let minZoom: CGFloat
    let maxZoom: CGFloat
    let supportsManualFocus: Bool
    let supportsManualExposure: Bool
    let isoMin: Float
    let isoMax: Float
    let minExposureSeconds: Double
    let maxExposureSeconds: Double
}

struct ProControlsState {
    var afLocked: Bool = false
    var manualFocusEnabled: Bool = false
    var lensPosition: Float = 0.5 // 0.0 macro -> 1.0 infinity
    var aeLocked: Bool = false
    var manualExposureEnabled: Bool = false
    var exposureBiasEV: Float = 0.0
    var iso: Float = 200
    var shutterDenom: Int = 60
    var awbLocked: Bool = false
    var wbMode: WhiteBalanceMode = .auto
    var wbKelvin: Float = 5500
}

struct AudioInputOption: Identifiable, Equatable {
    let id: String // empty = system auto
    let name: String
    let shortTag: String
}

struct RecordedClip: Identifiable {
    let id: URL
    let url: URL
    let displayName: String
    let sizeBytes: Int64
    let modifiedDate: Date
    let isExternalUSB: Bool
}

struct RecordingTelemetry {
    var isRecording: Bool = false
    var isStarting: Bool = false
    var elapsedSeconds: TimeInterval = 0
    var partNumber: Int = 1
    var currentPartBytes: Int64 = 0
    var totalSessionBytes: Int64 = 0
    var writeSpeedMBps: Double = 0
    var isSlowWrite: Bool = false
    var activeFileName: String = ""
    var splitProgress: Double = 0
    var lastSavedMessage: String?
}

struct AppSettings: Codable {
    var storageMode: StorageMode = .device
    var filePrefix: String = "VID"
    var autoSplit: AutoSplitOption = .gb3_5
    var resolution: VideoResolutionOption = .hd1080
    var fps: Int = 30
    var bitrateMbps: Int = 0 // 0 = Auto
    var codec: VideoCodecOption = .h264
    var stabilizationEnabled: Bool = true
    var audioMuted: Bool = false
    var gridMode: GridMode = .thirds
    var mirrorFrontPreview: Bool = true
    var keepScreenOn: Bool = true
    var showHistogram: Bool = false
    var showLevel: Bool = true

    func effectiveBitrateMbps() -> Int {
        if bitrateMbps > 0 { return bitrateMbps }
        let base: Int
        switch resolution {
        case .uhd4k: base = fps >= 50 ? 60 : 40
        case .hd1080: base = fps >= 50 ? 28 : 18
        case .hd720: base = fps >= 50 ? 14 : 10
        }
        return codec == .hevc ? max(4, Int(Double(base) * 0.7)) : base
    }
}

final class SettingsStore: ObservableObject {
    @Published var settings: AppSettings {
        didSet { save() }
    }

    private let key = "direct_usb_cam_ios_settings_v2"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum Formatters {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    static func bytes(_ count: Int64) -> String {
        guard count >= 0 else { return "—" }
        let gb = Double(count) / (1024 * 1024 * 1024)
        if gb >= 1.0 { return String(format: "%.2f GB", gb) }
        let mb = Double(count) / (1024 * 1024)
        if mb >= 1.0 { return String(format: "%.1f MB", mb) }
        return String(format: "%.0f KB", Double(count) / 1024)
    }

    static func remainingTime(freeBytes: Int64, bitrateMbps: Int) -> String {
        guard freeBytes > 0, bitrateMbps > 0 else { return "—" }
        let bytesPerSec = ((Double(bitrateMbps) + 0.25) * 1_000_000.0) / 8.0
        let secs = Int64(Double(freeBytes) / bytesPerSec)
        let h = secs / 3600
        let m = (secs % 3600) / 60
        if h > 0 { return "~\(h)h \(m)m" }
        if m > 0 { return "~\(m)m" }
        return "<1m"
    }
}
