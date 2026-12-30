import Foundation
import AVFoundation
import UIKit

final class CameraEngine: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var lenses: [CameraLensOption] = []
    @Published var activeLens: CameraLensOption?
    @Published var telemetry = RecordingTelemetry()
    @Published var proState = ProControlsState()
    @Published var zoomFactor: CGFloat = 1.0
    @Published var torchEnabled: Bool = false
    @Published var histogramBins: [Float] = Array(repeating: 0, count: 32)
    @Published var errorMessage: String?
    @Published var statusBanner: String?
    @Published var hasPermissions: Bool = false

    private weak var storageManager: StorageManager?
    private weak var audioManager: AudioSessionManager?

    private let sessionQueue = DispatchQueue(label: "com.directusb.cam.session")
    private let videoOutputQueue = DispatchQueue(label: "com.directusb.cam.video", qos: .userInitiated)
    private let audioOutputQueue = DispatchQueue(label: "com.directusb.cam.audio", qos: .userInitiated)

    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var videoOutput = AVCaptureVideoDataOutput()
    private var audioOutput = AVCaptureAudioDataOutput()
    private var activeDevice: AVCaptureDevice?
    private var deviceMap: [String: AVCaptureDevice] = [:]

    private var currentSettings = AppSettings()
    private var showHistogramFlag = false

    // AVAssetWriter state (direct to USB pendrive / Device)
    private var assetWriter: AVAssetWriter?
    private var videoWriterInput: AVAssetWriterInput?
    private var audioWriterInput: AVAssetWriterInput?
    private var activeOutputURL: URL?
    private var writerSessionStarted = false
    private var pendingSplitSwap = false
    private var sessionTimestamp = ""
    private var partNumber = 1
    private var recordingStartTime: Date = .distantPast
    private var completedPartsBytes: Int64 = 0
    private var lastSampleTime: Date = .distantPast
    private var lastSampleBytes: Int64 = 0
    private var smoothedSpeedMBps: Double = 0
    private var lastTelemetryTick: Date = .distantPast
    private var lastHistogramTick: Date = .distantPast

    func attachManagers(storage: StorageManager, audio: AudioSessionManager) {
        self.storageManager = storage
        self.audioManager = audio
        checkPermissionsAndStart()
    }

    func checkPermissionsAndStart() {
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if camStatus == .authorized && micStatus == .authorized {
            hasPermissions = true
            audioManager?.configureSession()
            sessionQueue.async {
                self.discoverLensesAndConfigure()
            }
        } else {
            hasPermissions = false
        }
    }

    func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .video) { camGranted in
            AVCaptureDevice.requestAccess(for: .audio) { micGranted in
                DispatchQueue.main.async {
                    self.hasPermissions = camGranted && micGranted
                    if self.hasPermissions {
                        self.audioManager?.configureSession()
                        self.sessionQueue.async {
                            self.discoverLensesAndConfigure()
                        }
                    } else {
                        self.errorMessage = "Camera and Microphone permissions are required."
                    }
                }
            }
        }
    }

    func updateSettings(_ settings: AppSettings) {
        let old = currentSettings
        currentSettings = settings
        showHistogramFlag = settings.showHistogram
        guard !telemetry.isRecording else { return }

        if old.resolution != settings.resolution || old.fps != settings.fps || old.stabilizationEnabled != settings.stabilizationEnabled {
            sessionQueue.async {
                self.applyFormatAndFPS(settings: settings)
            }
        }
    }

    private func discoverLensesAndConfigure() {
        var types: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera,
            .builtInWideAngleCamera,
            .builtInTelephotoCamera,
            .builtInTrueDepthCamera
        ]
        if #available(iOS 17.0, *) {
            types.append(.external)
        }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .unspecified
        )

        var newMap: [String: AVCaptureDevice] = [:]
        var options: [CameraLensOption] = []

        for device in discovery.devices {
            newMap[device.uniqueID] = device
            let isExt: Bool
            if #available(iOS 17.0, *) {
                isExt = device.deviceType == .external
            } else {
                isExt = false
            }

            let chip: String
            let label: String
            if isExt {
                chip = "USB"
                label = device.localizedName
            } else if device.position == .front {
                chip = "Front"
                label = "Front Camera"
            } else {
                switch device.deviceType {
                case .builtInUltraWideCamera:
                    chip = "0.5×"
                    label = "Ultra Wide (0.5×)"
                case .builtInWideAngleCamera:
                    chip = "1×"
                    label = "Main Wide (1×)"
                case .builtInTelephotoCamera:
                    chip = "Tele"
                    label = device.localizedName
                default:
                    chip = "Back"
                    label = device.localizedName
                }
            }

            let fmt = device.activeFormat
            options.append(
                CameraLensOption(
                    id: device.uniqueID,
                    chipLabel: chip,
                    fullLabel: label,
                    position: device.position,
                    isExternal: isExt,
                    hasTorch: device.hasTorch,
                    minZoom: 1.0,
                    maxZoom: min(10.0, device.activeFormat.videoMaxZoomFactor),
                    supportsManualFocus: device.isLockingFocusWithCustomLensPositionSupported,
                    supportsManualExposure: device.isExposureModeSupported(.custom),
                    isoMin: fmt.minISO,
                    isoMax: fmt.maxISO,
                    minExposureSeconds: CMTimeGetSeconds(fmt.minExposureDuration),
                    maxExposureSeconds: min(0.2, CMTimeGetSeconds(fmt.maxExposureDuration))
                )
            )
        }

        // Order: 0.5×, 1×, Tele, Front, USB
        let sorted = options.sorted { a, b in
            func rank(_ opt: CameraLensOption) -> Int {
                if opt.isExternal { return 5 }
                if opt.position == .front { return 4 }
                if opt.chipLabel == "0.5×" { return 0 }
                if opt.chipLabel == "1×" { return 1 }
                return 2
            }
            return rank(a) < rank(b)
        }

        self.deviceMap = newMap
        let defaultOpt = sorted.first { $0.chipLabel == "1×" } ?? sorted.first

        DispatchQueue.main.async {
            self.lenses = sorted
            if let def = defaultOpt {
                self.activeLens = def
                self.proState.iso = min(max(200, def.isoMin), def.isoMax)
            }
        }

        guard let targetOpt = defaultOpt, let targetDevice = newMap[targetOpt.id] else {
            DispatchQueue.main.async {
                self.errorMessage = "No camera found."
            }
            return
        }

        configureSession(with: targetDevice)
    }

    private func configureSession(with device: AVCaptureDevice) {
        session.beginConfiguration()
        session.sessionPreset = .inputPriority

        if let oldVideo = videoInput {
            session.removeInput(oldVideo)
            videoInput = nil
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
                videoInput = input
                activeDevice = device
            }
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.errorMessage = "Could not open camera: \(error.localizedDescription)"
            }
            return
        }

        if audioInput == nil, let mic = AVCaptureDevice.default(for: .audio) {
            if let aInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(aInput) {
                session.addInput(aInput)
                audioInput = aInput
            }
        }

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoOutputQueue)
        if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }

        audioOutput.setSampleBufferDelegate(self, queue: audioOutputQueue)
        if !session.outputs.contains(audioOutput), session.canAddOutput(audioOutput) {
            session.addOutput(audioOutput)
        }

        session.commitConfiguration()
        applyFormatAndFPS(settings: currentSettings)

        if !session.isRunning {
            session.startRunning()
        }
    }

    private func applyFormatAndFPS(settings: AppSettings) {
        guard let device = activeDevice else { return }
        let targetW = Int32(settings.resolution.width)
        let targetH = Int32(settings.resolution.height)
        let targetFPS = Double(settings.fps)

        // Pick best matching format
        let candidate = device.formats.first { fmt in
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            let supportsFPS = fmt.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= targetFPS && $0.maxFrameRate >= targetFPS
            }
            return dims.width == targetW && dims.height == targetH && supportsFPS
        } ?? device.formats.first { fmt in
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            return dims.width == targetW && dims.height == targetH
        }

        do {
            try device.lockForConfiguration()
            if let fmt = candidate {
                device.activeFormat = fmt
            }
            let frameDuration = CMTime(value: 1, timescale: CMTimeScale(settings.fps))
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where: {
                $0.minFrameRate <= targetFPS && $0.maxFrameRate >= targetFPS
            }) {
                device.activeVideoMinFrameDuration = frameDuration
                device.activeVideoMaxFrameDuration = frameDuration
            }
            if let conn = videoOutput.connection(with: .video) {
                if conn.isVideoStabilizationSupported {
                    conn.preferredVideoStabilizationMode = settings.stabilizationEnabled ? .standard : .off
                }
            }
            device.unlockForConfiguration()
        } catch {
            print("Failed applying format: \(error)")
        }
    }

    func selectLens(_ option: CameraLensOption) {
        guard !telemetry.isRecording, let device = deviceMap[option.id] else { return }
        activeLens = option
        zoomFactor = 1.0
        torchEnabled = false
        proState = ProControlsState(iso: min(max(200, option.isoMin), option.isoMax))
        sessionQueue.async {
            self.configureSession(with: device)
        }
    }

    func cycleCamera() {
        guard !telemetry.isRecording, lenses.count > 1, let cur = activeLens else { return }
        let idx = lenses.firstIndex(of: cur) ?? 0
        selectLens(lenses[(idx + 1) % lenses.count])
    }

    func setZoom(_ factor: CGFloat) {
        guard let device = activeDevice else { return }
        let maxZ = min(10.0, device.activeFormat.videoMaxZoomFactor)
        let clamped = max(1.0, min(factor, maxZ))
        zoomFactor = clamped
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func rampZoom(to factor: CGFloat, rate: Float = 2.0) {
        guard let device = activeDevice else { return }
        let maxZ = min(10.0, device.activeFormat.videoMaxZoomFactor)
        let clamped = max(1.0, min(factor, maxZ))
        zoomFactor = clamped
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                device.ramp(toVideoZoomFactor: clamped, withRate: rate)
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func toggleTorch() {
        guard let device = activeDevice, device.hasTorch else { return }
        let next = !torchEnabled
        torchEnabled = next
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                device.torchMode = next ? .on : .off
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func tapToFocus(point: CGPoint) {
        guard let device = activeDevice, !proState.afLocked, !proState.manualFocusEnabled else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = point
                    device.focusMode = .autoFocus
                }
                if !self.proState.aeLocked && !self.proState.manualExposureEnabled &&
                    device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose) {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    // ---------- PRO MODE CONTROLS ----------

    func setAfLocked(_ locked: Bool) {
        proState.afLocked = locked
        if locked { proState.manualFocusEnabled = false }
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if locked && device.isFocusModeSupported(.locked) {
                    device.focusMode = .locked
                } else if !locked && device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setManualFocus(enabled: Bool, lensPosition: Float) {
        let clamped = max(0, min(1, lensPosition))
        proState.manualFocusEnabled = enabled
        proState.afLocked = false
        proState.lensPosition = clamped
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if enabled && device.isLockingFocusWithCustomLensPositionSupported {
                    device.setFocusModeLocked(lensPosition: clamped, completionHandler: nil)
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setAeLocked(_ locked: Bool) {
        proState.aeLocked = locked
        if locked { proState.manualExposureEnabled = false }
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if locked && device.isExposureModeSupported(.locked) {
                    device.exposureMode = .locked
                } else if !locked && device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setExposureBiasEV(_ ev: Float) {
        proState.exposureBiasEV = ev
        if proState.manualExposureEnabled { proState.manualExposureEnabled = false }
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                let clamped = max(device.minExposureTargetBias, min(device.maxExposureTargetBias, ev))
                device.setExposureTargetBias(clamped, completionHandler: nil)
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setManualExposure(enabled: Bool, iso: Float, shutterDenom: Int) {
        proState.manualExposureEnabled = enabled
        proState.aeLocked = false
        proState.iso = iso
        proState.shutterDenom = shutterDenom
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if enabled && device.isExposureModeSupported(.custom) {
                    let fmt = device.activeFormat
                    let safeISO = max(fmt.minISO, min(fmt.maxISO, iso))
                    let rawDur = CMTime(value: 1, timescale: CMTimeScale(max(1, shutterDenom)))
                    let safeDur = max(fmt.minExposureDuration, min(fmt.maxExposureDuration, rawDur))
                    device.setExposureModeCustom(duration: safeDur, iso: safeISO, completionHandler: nil)
                } else if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setAwbLocked(_ locked: Bool) {
        proState.awbLocked = locked
        if locked && proState.wbMode == .manual { proState.wbMode = .auto }
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if locked && device.isWhiteBalanceModeSupported(.locked) {
                    device.whiteBalanceMode = .locked
                } else if !locked && device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setWhiteBalance(mode: WhiteBalanceMode, kelvin: Float) {
        proState.wbMode = mode
        proState.awbLocked = false
        proState.wbKelvin = max(2000, min(9000, kelvin))
        guard let device = activeDevice else { return }
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if mode == .auto {
                    if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                        device.whiteBalanceMode = .continuousAutoWhiteBalance
                    }
                } else if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                    let targetK = mode == .manual ? self.proState.wbKelvin : mode.kelvinHint
                    let tempTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                        temperature: targetK,
                        tint: 0
                    )
                    var gains = device.deviceWhiteBalanceGains(for: tempTint)
                    let maxGain = device.maxWhiteBalanceGain
                    gains.redGain = max(1.0, min(maxGain, gains.redGain))
                    gains.greenGain = max(1.0, min(maxGain, gains.greenGain))
                    gains.blueGain = max(1.0, min(maxGain, gains.blueGain))
                    device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    // ---------- DIRECT RECORDING (AVAssetWriter -> USB / Device) ----------

    func startRecording(settings: AppSettings) {
        currentSettings = settings
        guard let storage = storageManager else { return }
        guard !telemetry.isRecording && !telemetry.isStarting else { return }

        if settings.storageMode == .externalUSB && storage.activeDirectory(for: .externalUSB) == nil {
            errorMessage = storage.warningMessage ?? "Select a connected USB pendrive folder first."
            return
        }

        telemetry.isStarting = true
        sessionTimestamp = storage.newSessionTimestamp()
        partNumber = 1
        completedPartsBytes = 0
        smoothedSpeedMBps = 0
        recordingStartTime = Date()
        lastSampleTime = Date()
        lastSampleBytes = 0
        pendingSplitSwap = false

        videoOutputQueue.async {
            self.beginNewWriterPart(settings: settings)
        }
    }

    private func beginNewWriterPart(settings: AppSettings) {
        guard let storage = storageManager else { return }
        do {
            let url = try storage.makeOutputURL(
                mode: settings.storageMode,
                prefix: settings.filePrefix,
                timestamp: sessionTimestamp,
                part: partNumber
            )
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

            let bitrateBps = settings.effectiveBitrateMbps() * 1_000_000
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: settings.codec.avCodec,
                AVVideoWidthKey: settings.resolution.width,
                AVVideoHeightKey: settings.resolution.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrateBps,
                    AVVideoMaxKeyFrameIntervalKey: settings.fps
                ]
            ]
            let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vInput.expectsMediaDataInRealTime = true
            if writer.canAdd(vInput) { writer.add(vInput) }

            var aInput: AVAssetWriterInput?
            if !settings.audioMuted {
                let audioSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 128_000
                ]
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                input.expectsMediaDataInRealTime = true
                if writer.canAdd(input) {
                    writer.add(input)
                    aInput = input
                }
            }

            writer.startWriting()
            self.assetWriter = writer
            self.videoWriterInput = vInput
            self.audioWriterInput = aInput
            self.activeOutputURL = url
            self.writerSessionStarted = false
            self.lastSampleBytes = 0
            self.lastSampleTime = Date()

            let part = self.partNumber
            let name = url.lastPathComponent
            DispatchQueue.main.async {
                self.telemetry.isRecording = true
                self.telemetry.isStarting = false
                self.telemetry.partNumber = part
                self.telemetry.activeFileName = name
                if part > 1 {
                    self.statusBanner = "Auto-split → Part \(part) (\(name))"
                }
            }
        } catch {
            DispatchQueue.main.async {
                self.telemetry.isRecording = false
                self.telemetry.isStarting = false
                self.errorMessage = "Could not start recording: \(error.localizedDescription)"
            }
        }
    }

    func stopRecording() {
        guard telemetry.isRecording || telemetry.isStarting else { return }
        pendingSplitSwap = false
        videoOutputQueue.async {
            self.finishCurrentWriter(startNextPart: false)
        }
    }

    private func finishCurrentWriter(startNextPart: Bool) {
        guard let writer = assetWriter else { return }
        let savedURL = activeOutputURL
        let partBytes = currentFileSize(savedURL)

        videoWriterInput?.markAsFinished()
        audioWriterInput?.markAsFinished()
        assetWriter = nil
        videoWriterInput = nil
        audioWriterInput = nil
        activeOutputURL = nil
        writerSessionStarted = false

        writer.finishWriting { [weak self] in
            guard let self = self else { return }
            if startNextPart {
                self.completedPartsBytes += partBytes
                self.partNumber += 1
                self.videoOutputQueue.async {
                    self.beginNewWriterPart(settings: self.currentSettings)
                }
            } else {
                let loc = self.currentSettings.storageMode == .externalUSB ? "USB" : "Device"
                DispatchQueue.main.async {
                    self.telemetry = RecordingTelemetry()
                    if let url = savedURL {
                        self.statusBanner = "Saved to \(loc): \(url.lastPathComponent)"
                    }
                    self.storageManager?.refreshSpace(mode: self.currentSettings.storageMode)
                }
            }
        }
    }

    private func currentFileSize(_ url: URL?) -> Int64 {
        guard let url = url,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }

    private func updateHistogramIfNeeded(_ sampleBuffer: CMSampleBuffer) {
        guard showHistogramFlag else { return }
        let now = Date()
        guard now.timeIntervalSince(lastHistogramTick) > 0.35 else { return }
        lastHistogramTick = now
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)

        var bins = [Int](repeating: 0, count: 32)
        let stepX = max(1, width / 64)
        let stepY = max(1, height / 36)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var y = 0
        while y < height {
            var x = 0
            let row = ptr.advanced(by: y * bytesPerRow)
            while x < width {
                let luma = Int(row[x])
                bins[min(31, luma / 8)] += 1
                x += stepX
            }
            y += stepY
        }
        let maxVal = Float(max(1, bins.max() ?? 1))
        let normalized = bins.map { Float($0) / maxVal }
        DispatchQueue.main.async {
            self.histogramBins = normalized
        }
    }

    func stopSession() {
        if telemetry.isRecording { stopRecording() }
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
}

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output === audioOutput {
            audioManager?.processAudioSampleBuffer(sampleBuffer, muted: currentSettings.audioMuted)
            if let writer = assetWriter, writerSessionStarted, let aInput = audioWriterInput, aInput.isReadyForMoreMediaData {
                aInput.append(sampleBuffer)
            }
            return
        }

        // Video frame
        updateHistogramIfNeeded(sampleBuffer)

        if let writer = assetWriter, writer.status == .writing {
            if !writerSessionStarted {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                writer.startSession(atSourceTime: pts)
                writerSessionStarted = true
            }
            if let vInput = videoWriterInput, vInput.isReadyForMoreMediaData {
                vInput.append(sampleBuffer)
            }

            let now = Date()
            if now.timeIntervalSince(lastTelemetryTick) >= 0.4 {
                lastTelemetryTick = now
                let partBytes = currentFileSize(activeOutputURL)
                let dt = max(0.05, now.timeIntervalSince(lastSampleTime))
                let delta = max(0, partBytes - lastSampleBytes)
                let instSpeed = (Double(delta) / (1024 * 1024)) / dt
                smoothedSpeedMBps = smoothedSpeedMBps < 0.01 ? instSpeed : smoothedSpeedMBps * 0.65 + instSpeed * 0.35
                lastSampleTime = now
                lastSampleBytes = partBytes

                let elapsed = now.timeIntervalSince(recordingStartTime)
                let expectedMBps = Double(currentSettings.effectiveBitrateMbps()) / 8.0
                let slow = elapsed > 4.0 && smoothedSpeedMBps > 0 && smoothedSpeedMBps < expectedMBps * 0.45
                let splitLimit = currentSettings.autoSplit.bytes
                let splitProg = splitLimit > 0 ? min(1.0, Double(partBytes) / Double(splitLimit)) : 0

                DispatchQueue.main.async {
                    self.telemetry.elapsedSeconds = elapsed
                    self.telemetry.currentPartBytes = partBytes
                    self.telemetry.totalSessionBytes = self.completedPartsBytes + partBytes
                    self.telemetry.writeSpeedMBps = self.smoothedSpeedMBps
                    self.telemetry.isSlowWrite = slow
                    self.telemetry.splitProgress = splitProg
                }

                if splitLimit > 0 && partBytes >= splitLimit && !pendingSplitSwap {
                    pendingSplitSwap = true
                    finishCurrentWriter(startNextPart: true)
                }
            }
        }
    }
}
