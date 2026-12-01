#if DEBUG
import Foundation
import Testing
@testable import EarshotMac

/// Debug builds keep the Capture Spike. Release builds compile none of it:
/// `make check` checks the sources and `check-apple.sh` scans the Release binary.
@Suite struct MacDebugMenuTests {
    @Test func captureSpikeIsInDebugBuilds() {
        #expect(CaptureSpikeScene.windowID == "capture-spike")
        // The type name is the marker `check-apple.sh` looks for in the binaries.
        #expect(String(describing: CaptureSpikeView.self) == "CaptureSpikeView")
    }
}
#endif
