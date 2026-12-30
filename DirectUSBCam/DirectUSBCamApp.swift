import SwiftUI

@main
struct DirectUSBCamApp: App {
    @StateObject private var store = SettingsStore()
    @StateObject private var storageManager = StorageManager()
    @StateObject private var audioManager = AudioSessionManager()
    @StateObject private var cameraEngine = CameraEngine()
    @StateObject private var levelMonitor = LevelMonitor()

    var body: some Scene {
        WindowGroup {
            CameraView(
                store: store,
                storageManager: storageManager,
                audioManager: audioManager,
                cameraEngine: cameraEngine,
                levelMonitor: levelMonitor
            )
            .preferredColorScheme(.dark)
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = store.settings.keepScreenOn
                cameraEngine.attachManagers(storage: storageManager, audio: audioManager)
            }
            .onChange(of: store.settings.keepScreenOn) { newValue in
                UIApplication.shared.isIdleTimerDisabled = newValue
            }
        }
    }
}
