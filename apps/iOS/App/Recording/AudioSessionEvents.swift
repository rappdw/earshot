import AVFAudio
import EarshotCore
import Foundation
import UIKit

/// Forwards the system notifications the recorder cares about. Registered once
/// for the life of the app. Every handler runs on the main queue, where the
/// recorder's control methods belong. Only the legacy interruption
/// notification is used: the iOS 27 lifecycle names are not in the iOS 26 SDK.
enum AudioSessionEvents {
    static func register(recorder: MeetingRecorder, logger: AppLogger) {
        let center = NotificationCenter.default

        _ = center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                               queue: .main) { note in
            let info = note.userInfo
            let typeValue = (info?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue ?? 0
            let reasonValue = (info?[AVAudioSessionInterruptionReasonKey] as? NSNumber)?.uintValue ?? 0
            let optionValue = (info?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionValue).contains(.shouldResume)
            guard let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
            logger.info("interruption type \(typeValue) reason \(reasonValue) resume \(shouldResume)")
            switch type {
            case .began: recorder.interruptionBegan()
            case .ended: recorder.interruptionEnded(shouldResume: shouldResume)
            @unknown default: break
            }
        }

        _ = center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil,
                               queue: .main) { _ in
            logger.info("engine configuration changed")
            recorder.inputConfigurationChanged()
        }

        _ = center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil,
                               queue: .main) { _ in
            logger.info("media services were reset")
            recorder.mediaServicesReset()
        }

        _ = center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                               queue: .main) { _ in
            recorder.appBecameActive()
        }
    }
}
