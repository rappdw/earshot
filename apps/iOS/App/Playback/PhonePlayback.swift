import AVFAudio
import EarshotCore
import Foundation

extension PlaybackModel {
    /// The iPhone's player. Playback uses the `.playback` category with the
    /// spoken-audio mode and releases the session when it stops. Nothing is
    /// published to Now Playing or the remote commands, so nothing shows on the
    /// lock screen.
    static func live(recorder: RecorderModel) -> PlaybackModel {
        let logger = AppLogger.app("playback")
        return PlaybackModel(
            recordingInProgress: { [weak recorder] in (recorder?.phaseName ?? RecordingPhaseName.idle.rawValue)
                != RecordingPhaseName.idle.rawValue },
            activateSession: {
                let session = AVAudioSession.sharedInstance()
                do {
                    try session.setCategory(.playback, mode: .spokenAudio, options: [])
                    try session.setActive(true)
                    return true
                } catch {
                    let code = (error as NSError).code
                    logger.error("playback session failed code \(code)")
                    return false
                }
            },
            deactivateSession: {
                do {
                    try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                } catch {
                    let code = (error as NSError).code
                    logger.error("playback session release failed code \(code)")
                }
            })
    }

    /// Loads the meeting in the iPhone's meetings folder: its far, then near, audio.
    func loadPhoneMeeting(folderName: String) {
        let root = PhoneMeetingsLocation.root(applicationSupport: URL.applicationSupportDirectory)
        let files = PhoneMeetingsLocation.folder(named: folderName, in: root)
            .map { MeetingPlaybackFiles.files(in: $0.url) } ?? []
        load(key: folderName, files: files)
    }
}
