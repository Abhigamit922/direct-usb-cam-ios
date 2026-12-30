import SwiftUI

struct CameraView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var storageManager: StorageManager
    @ObservedObject var audioManager: AudioSessionManager
    @ObservedObject var cameraEngine: CameraEngine
    @ObservedObject var levelMonitor: LevelMonitor

    @State private var showProPanel = false
    @State private var showZoomSlider = false
    @State private var showSettings = false
    @State private var showClips = false
    @State private var showFolderPicker = false
    @State private var focusReticlePoint: CGPoint?
    @State private var pinchStartZoom: CGFloat = 1.0

    private let accentBlue = Color(red: 0.22, green: 0.74, blue: 0.97)
    private let usbGreen = Color(red: 0.13, green: 0.77, blue: 0.37)
    private let recRed = Color(red: 0.94, green: 0.27, blue: 0.27)

    var body: some View {
        if !cameraEngine.hasPermissions {
            permissionGate
        } else {
            mainViewfinder
                .onAppear {
                    storageManager.refreshSpace(mode: store.settings.storageMode)
                    cameraEngine.updateSettings(store.settings)
                    if store.settings.showLevel { levelMonitor.start() }
                }
                .onChange(of: store.settings.showLevel) { enabled in
                    if enabled { levelMonitor.start() } else { levelMonitor.stop() }
                }
                .onChange(of: store.settings.resolution) { _ in cameraEngine.updateSettings(store.settings) }
                .onChange(of: store.settings.fps) { _ in cameraEngine.updateSettings(store.settings) }
                .onChange(of: store.settings.stabilizationEnabled) { _ in cameraEngine.updateSettings(store.settings) }
                .onChange(of: store.settings.showHistogram) { _ in cameraEngine.updateSettings(store.settings) }
                .sheet(isPresented: $showSettings) {
                    SettingsSheet(
                        settings: $store.settings,
                        storageManager: storageManager,
                        audioManager: audioManager,
                        isRecording: cameraEngine.telemetry.isRecording
                    ) { showSettings = false }
                }
                .sheet(isPresented: $showClips) {
                    ClipsSheet(storageManager: storageManager, mode: store.settings.storageMode) {
                        showClips = false
                    }
                }
                .sheet(isPresented: $showFolderPicker) {
                    DocumentFolderPicker { url in
                        storageManager.setExternalFolder(url)
                        store.settings.storageMode = .externalUSB
                    }
                }
        }
    }

    private var mainViewfinder: some View {
        ZStack {
            CameraPreviewView(
                session: cameraEngine.session,
                mirrorFront: store.settings.mirrorFrontPreview,
                isFront: cameraEngine.activeLens?.position == .front
            ) { viewPt, devicePt in
                focusReticlePoint = viewPt
                cameraEngine.tapToFocus(point: devicePt)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                    if focusReticlePoint == viewPt { focusReticlePoint = nil }
                }
            }
            .ignoresSafeArea()
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        cameraEngine.setZoom(pinchStartZoom * value)
                    }
                    .onEnded { _ in
                        pinchStartZoom = cameraEngine.zoomFactor
                    }
            )

            // Composition grid / 2.39:1 Cinema guides
            gridOverlay

            // Horizon level indicator
            if store.settings.showLevel {
                HorizonLevelView(rollDegrees: levelMonitor.rollDegrees)
            }

            // Tap-to-focus reticle
            if let pt = focusReticlePoint {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(accentBlue, lineWidth: 2)
                    .frame(width: 68, height: 68)
                    .position(pt)
                    .allowsHitTesting(false)
            }

            // Gradient scrims
            VStack {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 250)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // HUD Overlay
            VStack(spacing: 8) {
                topHUD
                Spacer()
                middleHUD
                Spacer()
                bottomDock
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color.black)
    }

    private var topHUD: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    if store.settings.storageMode == .externalUSB && !storageManager.isExternalReady {
                        showFolderPicker = true
                    } else {
                        showSettings = true
                    }
                } label: {
                    let isUSB = store.settings.storageMode == .externalUSB
                    let ready = isUSB ? storageManager.isExternalReady : true
                    let rem = Formatters.remainingTime(
                        freeBytes: storageManager.freeBytes,
                        bitrateMbps: store.settings.effectiveBitrateMbps()
                    )
                    HStack(spacing: 6) {
                        Image(systemName: isUSB ? "externaldrive.fill" : "iphone")
                            .font(.system(size: 13))
                            .foregroundColor(!ready ? .orange : (isUSB ? usbGreen : accentBlue))
                        Text(
                            !ready
                                ? "Select USB"
                                : (storageManager.freeBytes >= 0
                                    ? "\(isUSB ? "USB" : "DEV") • \(Formatters.bytes(storageManager.freeBytes)) • \(rem)"
                                    : (isUSB ? "USB Ready" : "Device"))
                        )
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.6))
                    .cornerRadius(20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(!ready ? Color.orange : (isUSB ? usbGreen.opacity(0.7) : Color.white.opacity(0.35)), lineWidth: 1)
                    )
                }

                Spacer()

                HStack(spacing: 6) {
                    hudCircleButton(
                        systemName: "grid",
                        active: store.settings.gridMode != .off,
                        activeColor: accentBlue
                    ) {
                        let all = GridMode.allCases
                        let idx = all.firstIndex(of: store.settings.gridMode) ?? 0
                        store.settings.gridMode = all[(idx + 1) % all.count]
                    }

                    if cameraEngine.activeLens?.hasTorch == true {
                        hudCircleButton(
                            systemName: cameraEngine.torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill",
                            active: cameraEngine.torchEnabled,
                            activeColor: .orange
                        ) {
                            cameraEngine.toggleTorch()
                        }
                    }

                    hudCircleButton(systemName: "gearshape.fill", active: false, activeColor: accentBlue) {
                        audioManager.refreshInputs()
                        storageManager.refreshSpace(mode: store.settings.storageMode)
                        showSettings = true
                    }
                }
            }

            if cameraEngine.telemetry.isRecording {
                recordingBadge
            } else {
                Button { showSettings = true } label: {
                    Text("\(store.settings.resolution.label) • \(store.settings.fps)fps • \(store.settings.effectiveBitrateMbps())M • \(store.settings.codec.shortLabel) • \(cameraEngine.activeLens?.chipLabel ?? "")")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.55))
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.22), lineWidth: 1))
                }
            }

            if let err = cameraEngine.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.white)
                    Text(err).font(.caption).foregroundColor(.white)
                    Spacer()
                    Button { cameraEngine.errorMessage = nil } label: {
                        Image(systemName: "xmark").foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(recRed.opacity(0.92))
                .cornerRadius(12)
            } else if let banner = cameraEngine.statusBanner {
                Text(banner)
                    .font(.caption)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.8))
                    .cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(usbGreen.opacity(0.6), lineWidth: 1))
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                            if cameraEngine.statusBanner == banner { cameraEngine.statusBanner = nil }
                        }
                    }
            }
        }
    }

    private var recordingBadge: some View {
        let t = cameraEngine.telemetry
        return HStack(spacing: 8) {
            Circle().fill(recRed).frame(width: 9, height: 9)
            Text(Formatters.duration(t.elapsedSeconds))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
            if store.settings.autoSplit.bytes > 0 {
                Text("P\(t.partNumber)").font(.system(size: 11, weight: .bold)).foregroundColor(accentBlue)
            }
            Text(Formatters.bytes(t.totalSessionBytes))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white)
            Text(String(format: "%.1f MB/s", t.writeSpeedMBps))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(t.isSlowWrite ? .orange : usbGreen)
            if t.isSlowWrite {
                Text("SLOW USB").font(.system(size: 10, weight: .bold)).foregroundColor(.orange)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.78))
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(t.isSlowWrite ? Color.orange : recRed.opacity(0.8), lineWidth: 1))
    }

    private var middleHUD: some View {
        HStack(alignment: .center) {
            // Left: PRO toggle + Quick AF Lock + Status Badges
            VStack(alignment: .leading, spacing: 8) {
                Button { showProPanel.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 12))
                        Text(showProPanel ? "PRO ON" : "PRO").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(showProPanel ? accentBlue : .white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(showProPanel ? accentBlue.opacity(0.24) : Color.black.opacity(0.55))
                    .cornerRadius(14)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(showProPanel ? accentBlue : Color.white.opacity(0.22), lineWidth: 1))
                }

                Button { cameraEngine.setAfLocked(!cameraEngine.proState.afLocked) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: cameraEngine.proState.afLocked ? "lock.fill" : "lock.open").font(.system(size: 12))
                        Text(cameraEngine.proState.afLocked ? "AF-L" : "AF").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(cameraEngine.proState.afLocked ? .orange : .white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(cameraEngine.proState.afLocked ? Color.orange.opacity(0.24) : Color.black.opacity(0.55))
                    .cornerRadius(14)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(cameraEngine.proState.afLocked ? Color.orange : Color.white.opacity(0.22), lineWidth: 1))
                }

                if cameraEngine.proState.manualFocusEnabled { statusTag("MF", color: accentBlue) }
                if cameraEngine.proState.aeLocked { statusTag("AE-L", color: .orange) }
                if cameraEngine.proState.manualExposureEnabled {
                    statusTag("ISO \(Int(cameraEngine.proState.iso)) 1/\(cameraEngine.proState.shutterDenom)", color: accentBlue)
                }
                if cameraEngine.proState.awbLocked {
                    statusTag("AWB-L", color: .orange)
                } else if cameraEngine.proState.wbMode != .auto {
                    let lbl = cameraEngine.proState.wbMode == .manual ? "\(Int(cameraEngine.proState.wbKelvin))K" : cameraEngine.proState.wbMode.rawValue
                    statusTag(lbl, color: accentBlue)
                }
            }

            Spacer()

            // Right: Live Histogram + Vertical Audio VU Meter
            VStack(alignment: .trailing, spacing: 8) {
                if store.settings.showHistogram {
                    HistogramView(bins: cameraEngine.histogramBins)
                }
                verticalVUMeter
            }
        }
    }

    private var verticalVUMeter: some View {
        Button { showSettings = true } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(audioManager.isClipping ? recRed : Color.white.opacity(0.2))
                    .frame(width: 7, height: 7)

                VStack(spacing: 2) {
                    let segments = 16
                    let active = store.settings.audioMuted ? 0 : Int((audioManager.level * Float(segments)).rounded())
                    let peakIdx = store.settings.audioMuted ? -1 : Int((audioManager.peakHold * Float(segments)).rounded()) - 1
                    ForEach((0..<segments).reversed(), id: \.self) { i in
                        let col: Color = i >= 14 ? recRed : (i >= 11 ? .orange : usbGreen)
                        let lit = i < active || i == peakIdx
                        Rectangle()
                            .fill(lit ? col : Color.white.opacity(0.16))
                            .frame(width: 9, height: 4.5)
                    }
                }

                Image(systemName: store.settings.audioMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 12))
                    .foregroundColor(store.settings.audioMuted ? recRed : .white)

                Text(store.settings.audioMuted ? "OFF" : audioManager.activeOption.shortTag)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(store.settings.audioMuted ? recRed : .gray)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.55))
            .cornerRadius(13)
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(audioManager.isClipping ? recRed : Color.white.opacity(0.22), lineWidth: 1))
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 10) {
            if showProPanel {
                ProControlsPanel(cameraEngine: cameraEngine, settings: $store.settings)
            }

            // LIVE ZOOM BAR (smooth zoom in/out during live recording & preview)
            if let lens = cameraEngine.activeLens, lens.maxZoom > 1.05 {
                liveZoomBar(maxZoom: lens.maxZoom)
            }

            // All-Lens Switcher Strip (0.5x, 1x, Tele, Front, USB Cam on iPadOS 17+)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(cameraEngine.lenses) { lens in
                        let selected = cameraEngine.activeLens == lens
                        let accent = lens.isExternal ? usbGreen : accentBlue
                        Button {
                            cameraEngine.selectLens(lens)
                        } label: {
                            Text(lens.chipLabel)
                                .font(.system(size: 11, weight: selected ? .bold : .medium))
                                .foregroundColor(selected ? .black : .white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selected ? accent : Color.clear)
                                .cornerRadius(14)
                        }
                        .disabled(cameraEngine.telemetry.isRecording && !selected)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .background(Color.black.opacity(0.6))
            .cornerRadius(18)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.2), lineWidth: 1))

            // Shutter Row
            HStack {
                Button { showClips = true } label: {
                    Image(systemName: "film.stack")
                        .font(.system(size: 20))
                        .foregroundColor(.white)
                        .frame(width: 54, height: 54)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                }

                Spacer()

                Button {
                    if cameraEngine.telemetry.isRecording || cameraEngine.telemetry.isStarting {
                        cameraEngine.stopRecording()
                    } else {
                        cameraEngine.startRecording(settings: store.settings)
                    }
                } label: {
                    ZStack {
                        Circle().stroke(Color.white, lineWidth: 4).frame(width: 80, height: 80)
                        if cameraEngine.telemetry.isRecording && cameraEngine.telemetry.splitProgress > 0.01 {
                            Circle()
                                .trim(from: 0, to: cameraEngine.telemetry.splitProgress)
                                .stroke(usbGreen, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .frame(width: 80, height: 80)
                        }
                        RoundedRectangle(cornerRadius: cameraEngine.telemetry.isRecording ? 8 : 29)
                            .fill(cameraEngine.telemetry.isStarting ? Color.orange : recRed)
                            .frame(
                                width: cameraEngine.telemetry.isRecording ? 30 : 58,
                                height: cameraEngine.telemetry.isRecording ? 30 : 58
                            )
                            .animation(.easeInOut(duration: 0.18), value: cameraEngine.telemetry.isRecording)
                    }
                }

                Spacer()

                Button { cameraEngine.cycleCamera() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 20))
                        .foregroundColor(cameraEngine.telemetry.isRecording ? .gray : .white)
                        .frame(width: 54, height: 54)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                }
                .disabled(cameraEngine.telemetry.isRecording)
            }
            .padding(.horizontal, 18)
        }
    }

    private func liveZoomBar(maxZoom: CGFloat) -> some View {
        VStack(spacing: 5) {
            if showZoomSlider {
                HStack(spacing: 8) {
                    Text("1.0×").font(.system(size: 10, design: .monospaced)).foregroundColor(.gray)
                    Slider(
                        value: Binding(
                            get: { cameraEngine.zoomFactor },
                            set: { cameraEngine.setZoom($0) }
                        ),
                        in: 1.0...maxZoom
                    )
                    .tint(accentBlue)
                    Text(String(format: "%.0f×", maxZoom)).font(.system(size: 10, design: .monospaced)).foregroundColor(.gray)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.76))
                .cornerRadius(14)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.22), lineWidth: 1))
                .padding(.horizontal, 20)
            }

            HStack(spacing: 5) {
                Button {
                    let step: CGFloat = cameraEngine.zoomFactor <= 1.25 ? 0.1 : (cameraEngine.zoomFactor <= 3 ? 0.25 : 0.5)
                    cameraEngine.rampZoom(to: cameraEngine.zoomFactor - step, rate: 2.5)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Circle())
                }

                Button { showZoomSlider.toggle() } label: {
                    Text(String(format: "%.1f×", cameraEngine.zoomFactor))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(showZoomSlider ? accentBlue : .white)
                        .padding(.horizontal, 8)
                }

                ForEach([CGFloat(1.0), CGFloat(2.0), CGFloat(3.0), CGFloat(5.0)].filter { $0 <= maxZoom }, id: \.self) { preset in
                    let close = abs(cameraEngine.zoomFactor - preset) < 0.12
                    Button {
                        cameraEngine.rampZoom(to: preset, rate: 3.0)
                    } label: {
                        Text("\(Int(preset))×")
                            .font(.system(size: 10, weight: close ? .bold : .medium))
                            .foregroundColor(close ? .black : .gray)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(close ? accentBlue : Color.clear)
                            .cornerRadius(10)
                    }
                }

                Button {
                    let step: CGFloat = cameraEngine.zoomFactor < 1.2 ? 0.1 : (cameraEngine.zoomFactor < 3 ? 0.25 : 0.5)
                    cameraEngine.rampZoom(to: cameraEngine.zoomFactor + step, rate: 2.5)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.65))
            .cornerRadius(18)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.22), lineWidth: 1))
        }
    }

    private var gridOverlay: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let col = Color.white.opacity(0.35)
                switch store.settings.gridMode {
                case .off:
                    break
                case .thirds:
                    var p = Path()
                    p.move(to: CGPoint(x: size.width / 3, y: 0))
                    p.addLine(to: CGPoint(x: size.width / 3, y: size.height))
                    p.move(to: CGPoint(x: size.width * 2 / 3, y: 0))
                    p.addLine(to: CGPoint(x: size.width * 2 / 3, y: size.height))
                    p.move(to: CGPoint(x: 0, y: size.height / 3))
                    p.addLine(to: CGPoint(x: size.width, y: size.height / 3))
                    p.move(to: CGPoint(x: 0, y: size.height * 2 / 3))
                    p.addLine(to: CGPoint(x: size.width, y: size.height * 2 / 3))
                    context.stroke(p, with: .color(col), lineWidth: 1)
                case .crosshair:
                    var p = Path()
                    let cx = size.width / 2
                    let cy = size.height / 2
                    p.move(to: CGPoint(x: cx - 22, y: cy))
                    p.addLine(to: CGPoint(x: cx + 22, y: cy))
                    p.move(to: CGPoint(x: cx, y: cy - 22))
                    p.addLine(to: CGPoint(x: cx, y: cy + 22))
                    context.stroke(p, with: .color(col), lineWidth: 1.4)
                    let inset = CGRect(x: size.width * 0.08, y: size.height * 0.12, width: size.width * 0.84, height: size.height * 0.76)
                    context.stroke(Path(inset), with: .color(Color.white.opacity(0.22)), lineWidth: 1)
                case .cinema:
                    let targetH = size.width / 2.39
                    if targetH < size.height {
                        let barH = (size.height - targetH) / 2
                        context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: barH)), with: .color(.black.opacity(0.45)))
                        context.fill(Path(CGRect(x: 0, y: size.height - barH, width: size.width, height: barH)), with: .color(.black.opacity(0.45)))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func hudCircleButton(systemName: String, active: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16))
                .foregroundColor(active ? activeColor : .white)
                .frame(width: 38, height: 38)
                .background(active ? activeColor.opacity(0.22) : Color.black.opacity(0.6))
                .clipShape(Circle())
                .overlay(Circle().stroke(active ? activeColor : Color.white.opacity(0.28), lineWidth: 1))
        }
    }

    private func statusTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.22))
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.65), lineWidth: 1))
    }

    private var permissionGate: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 52))
                .foregroundColor(usbGreen)
            Text("Direct USB Cam")
                .font(.title.bold())
                .foregroundColor(.white)
            Text("Grant Camera and Microphone permissions to record directly to your attached USB drive or iPhone storage.")
                .multilineTextAlignment(.center)
                .font(.subheadline)
                .foregroundColor(.gray)
                .padding(.horizontal, 28)
            Button {
                cameraEngine.requestPermissions()
            } label: {
                Text("Grant Permissions")
                    .fontWeight(.bold)
                    .foregroundColor(.black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(accentBlue)
                    .cornerRadius(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }
}
