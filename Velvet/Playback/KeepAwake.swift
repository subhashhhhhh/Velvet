import Foundation

/// Keeps the screen and the Mac awake while a video plays, as browsers do. mpv does this only
/// for windows of its own, and Velvet gives it a layer.
nonisolated final class KeepAwake {
    private var activity: (any NSObjectProtocol)?

    var isOn: Bool {
        get { activity != nil }
        set {
            guard newValue != isOn else { return }
            if newValue {
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Playing a video")
            } else if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
        }
    }

    // A player that goes away while it plays must not keep the Mac awake.
    deinit { isOn = false }
}
