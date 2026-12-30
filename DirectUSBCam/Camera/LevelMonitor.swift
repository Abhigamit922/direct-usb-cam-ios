import Foundation
import CoreMotion

final class LevelMonitor: ObservableObject {
    @Published var rollDegrees: Double = 0

    private let motionManager = CMMotionManager()
    private var smoothed: Double = 0

    func start() {
        guard !motionManager.isAccelerometerActive, motionManager.isAccelerometerAvailable else { return }
        motionManager.accelerometerUpdateInterval = 1.0 / 20.0
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let a = data?.acceleration else { return }
            let raw = atan2(a.x, -a.y) * 180.0 / .pi
            let snapped: Double
            if raw > 45 && raw <= 135 {
                snapped = raw - 90
            } else if raw < -45 && raw >= -135 {
                snapped = raw + 90
            } else if raw > 135 {
                snapped = raw - 180
            } else if raw < -135 {
                snapped = raw + 180
            } else {
                snapped = raw
            }
            self.smoothed = self.smoothed * 0.8 + snapped * 0.2
            self.rollDegrees = self.smoothed
        }
    }

    func stop() {
        if motionManager.isAccelerometerActive {
            motionManager.stopAccelerometerUpdates()
        }
    }
}
