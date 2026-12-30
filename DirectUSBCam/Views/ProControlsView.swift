import SwiftUI

private enum ProTab: String, CaseIterable, Identifiable {
    case focus = "FOCUS"
    case exposure = "EXP"
    case wb = "WB"
    case tools = "TOOLS"
    var id: String { rawValue }
}

struct ProControlsPanel: View {
    @ObservedObject var cameraEngine: CameraEngine
    @Binding var settings: AppSettings

    @State private var selectedTab: ProTab = .focus

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(ProTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(selectedTab == tab ? Color(red: 0.22, green: 0.74, blue: 0.97) : .gray)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(selectedTab == tab ? Color(red: 0.22, green: 0.74, blue: 0.97).opacity(0.22) : Color.white.opacity(0.08))
                            .cornerRadius(9)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(selectedTab == tab ? Color(red: 0.22, green: 0.74, blue: 0.97) : .clear, lineWidth: 1)
                            )
                    }
                }
            }

            switch selectedTab {
            case .focus: focusTab
            case .exposure: exposureTab
            case .wb: wbTab
            case .tools: toolsTab
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(red: 0.05, green: 0.06, blue: 0.09).opacity(0.88))
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.22), lineWidth: 1))
    }

    private var focusTab: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                proChip("AF-C Auto", active: !cameraEngine.proState.afLocked && !cameraEngine.proState.manualFocusEnabled, color: .green) {
                    cameraEngine.setAfLocked(false)
                    cameraEngine.setManualFocus(enabled: false, lensPosition: cameraEngine.proState.lensPosition)
                }
                proChip("AF Lock", active: cameraEngine.proState.afLocked, color: .orange) {
                    cameraEngine.setAfLocked(!cameraEngine.proState.afLocked)
                }
                proChip("Manual (MF)", active: cameraEngine.proState.manualFocusEnabled, enabled: cameraEngine.activeLens?.supportsManualFocus ?? false, color: Color(red: 0.22, green: 0.74, blue: 0.97)) {
                    cameraEngine.setManualFocus(enabled: !cameraEngine.proState.manualFocusEnabled, lensPosition: cameraEngine.proState.lensPosition)
                }
            }

            if cameraEngine.proState.manualFocusEnabled && (cameraEngine.activeLens?.supportsManualFocus ?? false) {
                HStack(spacing: 8) {
                    Text("Macro").font(.system(size: 10, weight: .bold)).foregroundColor(.gray)
                    Slider(
                        value: Binding(
                            get: { cameraEngine.proState.lensPosition },
                            set: { cameraEngine.setManualFocus(enabled: true, lensPosition: $0) }
                        ),
                        in: 0...1
                    )
                    .tint(Color(red: 0.22, green: 0.74, blue: 0.97))
                    Text("∞").font(.system(size: 13, weight: .bold)).foregroundColor(.gray)
                }
            }
        }
    }

    private var exposureTab: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                proChip("AE Auto", active: !cameraEngine.proState.aeLocked && !cameraEngine.proState.manualExposureEnabled, color: .green) {
                    cameraEngine.setAeLocked(false)
                    cameraEngine.setManualExposure(enabled: false, iso: cameraEngine.proState.iso, shutterDenom: cameraEngine.proState.shutterDenom)
                }
                proChip("AE Lock", active: cameraEngine.proState.aeLocked, color: .orange) {
                    cameraEngine.setAeLocked(!cameraEngine.proState.aeLocked)
                }
                proChip("ISO / SS", active: cameraEngine.proState.manualExposureEnabled, enabled: cameraEngine.activeLens?.supportsManualExposure ?? false, color: Color(red: 0.22, green: 0.74, blue: 0.97)) {
                    cameraEngine.setManualExposure(enabled: !cameraEngine.proState.manualExposureEnabled, iso: cameraEngine.proState.iso, shutterDenom: cameraEngine.proState.shutterDenom)
                }
            }

            if cameraEngine.proState.manualExposureEnabled {
                let isoMin = cameraEngine.activeLens?.isoMin ?? 50
                let isoMax = cameraEngine.activeLens?.isoMax ?? 3200
                let isos: [Float] = [50, 100, 200, 400, 800, 1600, 3200].filter { $0 >= isoMin && $0 <= isoMax }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        Text("ISO").font(.system(size: 10, weight: .bold)).foregroundColor(.gray)
                        ForEach(isos, id: \.self) { iso in
                            miniChip("\(Int(iso))", active: abs(cameraEngine.proState.iso - iso) < 10) {
                                cameraEngine.setManualExposure(enabled: true, iso: iso, shutterDenom: cameraEngine.proState.shutterDenom)
                            }
                        }
                    }
                }
                let denoms = [24, 30, 50, 60, 100, 120, 250, 500, 1000]
                let ideal = settings.fps * 2
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        Text("SS").font(.system(size: 10, weight: .bold)).foregroundColor(.gray)
                        ForEach(denoms, id: \.self) { d in
                            let star = abs(d - ideal) <= 10
                            miniChip(star ? "1/\(d)*" : "1/\(d)", active: cameraEngine.proState.shutterDenom == d) {
                                cameraEngine.setManualExposure(enabled: true, iso: cameraEngine.proState.iso, shutterDenom: d)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(String(format: "EV %+.1f", cameraEngine.proState.exposureBiasEV))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 58, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { cameraEngine.proState.exposureBiasEV },
                            set: { cameraEngine.setExposureBiasEV($0) }
                        ),
                        in: -3.0...3.0
                    )
                    .tint(Color(red: 0.22, green: 0.74, blue: 0.97))
                }
            }
        }
    }

    private var wbTab: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    miniChip("AWB Lock", active: cameraEngine.proState.awbLocked, activeColor: .orange) {
                        cameraEngine.setAwbLocked(!cameraEngine.proState.awbLocked)
                    }
                    ForEach(WhiteBalanceMode.allCases) { mode in
                        let title = mode == .manual ? "\(Int(cameraEngine.proState.wbKelvin))K" : mode.rawValue
                        miniChip(title, active: !cameraEngine.proState.awbLocked && cameraEngine.proState.wbMode == mode) {
                            cameraEngine.setWhiteBalance(mode: mode, kelvin: cameraEngine.proState.wbKelvin)
                        }
                    }
                }
            }
            if cameraEngine.proState.wbMode == .manual {
                HStack(spacing: 8) {
                    Text("2000K").font(.system(size: 10)).foregroundColor(.orange)
                    Slider(
                        value: Binding(
                            get: { cameraEngine.proState.wbKelvin },
                            set: { cameraEngine.setWhiteBalance(mode: .manual, kelvin: ($0 / 100).rounded() * 100) }
                        ),
                        in: 2000...9000
                    )
                    .tint(Color(red: 0.22, green: 0.74, blue: 0.97))
                    Text("9000K").font(.system(size: 10)).foregroundColor(.blue)
                }
            }
        }
    }

    private var toolsTab: some View {
        HStack(spacing: 8) {
            proChip("Histogram", active: settings.showHistogram, color: Color(red: 0.22, green: 0.74, blue: 0.97)) {
                settings.showHistogram.toggle()
            }
            proChip("Level", active: settings.showLevel, color: .green) {
                settings.showLevel.toggle()
            }
            proChip("Grid: \(settings.gridMode.label)", active: settings.gridMode != .off, color: Color(red: 0.22, green: 0.74, blue: 0.97)) {
                let all = GridMode.allCases
                let idx = all.firstIndex(of: settings.gridMode) ?? 0
                settings.gridMode = all[(idx + 1) % all.count]
            }
        }
    }

    private func proChip(_ label: String, active: Bool, enabled: Bool = true, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: active ? .bold : .medium))
                .foregroundColor(active ? color : (enabled ? .white : .gray.opacity(0.45)))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(active ? color.opacity(0.24) : Color.white.opacity(0.08))
                .cornerRadius(9)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(active ? color : Color.white.opacity(0.2), lineWidth: 1))
        }
        .disabled(!enabled)
    }

    private func miniChip(_ label: String, active: Bool, activeColor: Color = Color(red: 0.22, green: 0.74, blue: 0.97), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: active ? .bold : .medium))
                .foregroundColor(active ? .black : .white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(active ? activeColor : Color.white.opacity(0.12))
                .cornerRadius(8)
        }
    }
}

struct HistogramView: View {
    let bins: [Float]

    var body: some View {
        Canvas { context, size in
            guard !bins.isEmpty else { return }
            let barW = size.width / CGFloat(bins.count)
            for (i, val) in bins.enumerated() {
                let clamped = max(0, min(1, val))
                let barH = CGFloat(clamped) * size.height
                let rect = CGRect(x: CGFloat(i) * barW, y: size.height - barH, width: max(1, barW - 0.6), height: barH)
                let col: Color = (i >= bins.count - 2 && clamped > 0.45) ? .orange : Color.white.opacity(0.85)
                context.fill(Path(rect), with: .color(col))
            }
        }
        .padding(4)
        .frame(width: 104, height: 48)
        .background(Color.black.opacity(0.55))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.22), lineWidth: 1))
    }
}

struct HorizonLevelView: View {
    let rollDegrees: Double

    var body: some View {
        let isLevel = abs(rollDegrees) <= 1.2
        ZStack {
            HStack {
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 28, height: 1.5)
                Spacer()
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 28, height: 1.5)
            }
            HStack(spacing: 0) {
                Rectangle().fill(isLevel ? Color.green : Color.white.opacity(0.75)).frame(width: 38, height: isLevel ? 2.5 : 1.5)
                Circle().fill(isLevel ? Color.green : Color.white).frame(width: 5, height: 5)
                Rectangle().fill(isLevel ? Color.green : Color.white.opacity(0.75)).frame(width: 38, height: isLevel ? 2.5 : 1.5)
            }
            .rotationEffect(.degrees(-max(-25, min(25, rollDegrees))))
        }
        .frame(width: 160, height: 26)
        .allowsHitTesting(false)
    }
}
