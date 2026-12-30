import Foundation
import AVFoundation

final class AudioSessionManager: ObservableObject {
    @Published var availableInputs: [AudioInputOption] = [
        AudioInputOption(id: "", name: "System Auto Mic", shortTag: "AUTO")
    ]
    @Published var selectedInputID: String = ""
    @Published var level: Float = 0
    @Published var peakHold: Float = 0
    @Published var isClipping: Bool = false

    private var peakTimestamp: Date = .distantPast
    private var clipHoldUntil: Date = .distantPast
    private var portMap: [String: AVAudioSessionPortDescription] = [:]

    init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .videoRecording,
                options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
            )
            try session.setActive(true)
            refreshInputs()
        } catch {
            print("AVAudioSession error: \(error)")
        }
    }

    @objc private func handleRouteChange() {
        DispatchQueue.main.async {
            self.refreshInputs()
        }
    }

    func refreshInputs() {
        let session = AVAudioSession.sharedInstance()
        let inputs = session.availableInputs ?? []
        var options: [AudioInputOption] = [
            AudioInputOption(id: "", name: "System Auto Mic", shortTag: "AUTO")
        ]
        var map: [String: AVAudioSessionPortDescription] = [:]

        for port in inputs {
            map[port.uid] = port
            let tag: String
            switch port.portType {
            case .builtInMic: tag = "INT"
            case .usbAudio: tag = "USB"
            case .bluetoothHFP, .bluetoothLE, .bluetoothA2DP: tag = "BT"
            case .headsetMic, .lineIn: tag = "EXT"
            default: tag = "MIC"
            }
            options.append(AudioInputOption(id: port.uid, name: port.portName, shortTag: tag))
        }

        portMap = map
        availableInputs = options

        if !selectedInputID.isEmpty && map[selectedInputID] == nil {
            selectedInputID = ""
        }
    }

    func selectInput(id: String) {
        selectedInputID = id
        let session = AVAudioSession.sharedInstance()
        do {
            if id.isEmpty {
                try session.setPreferredInput(nil)
            } else if let port = portMap[id] {
                try session.setPreferredInput(port)
            }
        } catch {
            print("Failed setting preferred audio input: \(error)")
        }
    }

    var activeOption: AudioInputOption {
        availableInputs.first { $0.id == selectedInputID } ?? availableInputs[0]
    }

    func processAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer, muted: Bool) {
        guard !muted else {
            DispatchQueue.main.async {
                self.level = 0
                self.peakHold = 0
                self.isClipping = false
            }
            return
        }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length >= 2 else { return }

        let sampleCount = length / MemoryLayout<Int16>.size
        ptr.withMemoryRebound(to: Int16.self, capacity: sampleCount) { samples in
            var sumSq: Double = 0
            var peak: Int = 0
            let step = max(1, sampleCount / 512)
            var count = 0
            var i = 0
            while i < sampleCount {
                let s = abs(Int(samples[i]))
                if s > peak { peak = s }
                sumSq += Double(s * s)
                count += 1
                i += step
            }
            guard count > 0 else { return }
            let rms = sqrt(sumSq / Double(count))
            let db = rms > 1.0 ? 20.0 * log10(rms / 32767.0) : -60.0
            let normalized = Float(max(0.0, min(1.0, (db + 54.0) / 54.0)))
            let clip = peak >= 31500
            let now = Date()

            DispatchQueue.main.async {
                self.level = normalized
                if normalized >= self.peakHold || now.timeIntervalSince(self.peakTimestamp) > 0.9 {
                    self.peakHold = normalized
                    self.peakTimestamp = now
                } else {
                    self.peakHold = max(normalized, self.peakHold - 0.015)
                }
                if clip {
                    self.isClipping = true
                    self.clipHoldUntil = now.addingTimeInterval(1.2)
                } else if now > self.clipHoldUntil {
                    self.isClipping = false
                }
            }
        }
    }
}
