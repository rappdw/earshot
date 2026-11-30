import Testing
@testable import EarshotCore

struct CaptureDevicesTests {
    private func dev(_ uid: String, _ name: String, inputs: Int = 1, id: UInt32 = 0) -> AudioDeviceInfo {
        AudioDeviceInfo(objectID: id, uid: uid, name: name, inputStreamCount: inputs)
    }

    // MARK: List

    @Test func pickableKeepsOnlyDevicesWithInputs() {
        let list = [dev("a", "Mic"), dev("b", "Speakers", inputs: 0)]
        #expect(InputDeviceChoice.pickable(list).map(\.uid) == ["a"])
    }

    @Test func pickableHidesOwnAggregate() {
        let list = [dev("earshot-capture-123", "earshot capture", inputs: 2), dev("agg", "Aggregate Device", inputs: 2)]
        #expect(InputDeviceChoice.pickable(list).map(\.uid) == ["agg"])
    }

    @Test func pickableSortsByNameThenUID() {
        let list = [dev("z", "Zed"), dev("b", "alpha"), dev("a", "Alpha")]
        #expect(InputDeviceChoice.pickable(list).map(\.uid) == ["a", "b", "z"])
    }

    @Test func pickableDropsDuplicateUIDs() {
        let list = [dev("a", "First", id: 1), dev("a", "Second", id: 2)]
        let result = InputDeviceChoice.pickable(list)
        #expect(result.count == 1)
        #expect(result[0].name == "First")
    }

    // MARK: Initial selection

    @Test func initialSelectionIsDefault() {
        let p = [dev("a", "A"), dev("b", "B")]
        #expect(InputDeviceChoice.initialSelection(pickable: p, defaultUID: "b") == "b")
    }

    @Test func initialSelectionFallsBackToFirstWhenDefaultNotListable() {
        let p = [dev("a", "A"), dev("b", "B")]
        #expect(InputDeviceChoice.initialSelection(pickable: p, defaultUID: "gone") == "a")
        #expect(InputDeviceChoice.initialSelection(pickable: p, defaultUID: nil) == "a")
    }

    @Test func initialSelectionNilWhenNoInputs() {
        #expect(InputDeviceChoice.initialSelection(pickable: [], defaultUID: "a") == nil)
    }

    // MARK: Following changes

    @Test func reconcileKeepsCurrentWhenDeviceVanishes() {
        let p = [dev("b", "B")]
        #expect(InputDeviceChoice.reconcile(current: "a", pickable: p, defaultUID: "b") == "a")
    }

    @Test func reconcileKeepsCurrentWhenDefaultChanges() {
        let p = [dev("a", "A"), dev("b", "B")]
        #expect(InputDeviceChoice.reconcile(current: "a", pickable: p, defaultUID: "b") == "a")
    }

    @Test func reconcileFillsNilWhenDevicesAppear() {
        let p = [dev("a", "A"), dev("b", "B")]
        #expect(InputDeviceChoice.reconcile(current: nil, pickable: p, defaultUID: "b") == "b")
        #expect(InputDeviceChoice.reconcile(current: nil, pickable: [], defaultUID: "b") == nil)
    }

    @Test func entriesMarkSystemDefault() {
        let p = [dev("a", "USB Camera"), dev("b", "Other")]
        let e = InputDeviceChoice.entries(pickable: p, selection: "a", defaultUID: "a", lastKnownName: nil)
        #expect(e.map(\.label) == ["USB Camera (system default)", "Other"])
        #expect(e.allSatisfy { $0.isConnected })
    }

    @Test func entriesAppendMissingSelectionAsNotConnected() {
        let p = [dev("b", "Other")]
        let e = InputDeviceChoice.entries(pickable: p, selection: "a", defaultUID: nil, lastKnownName: "USB Camera")
        #expect(e.count == 2)
        #expect(e.last == InputDeviceEntry(uid: "a", label: "USB Camera (not connected)", isConnected: false))
    }

    @Test func entriesMissingSelectionWithoutNameSaysUnknownDevice() {
        let e = InputDeviceChoice.entries(pickable: [], selection: "a", defaultUID: nil, lastKnownName: nil)
        #expect(e == [InputDeviceEntry(uid: "a", label: "Unknown device (not connected)", isConnected: false)])
    }

    @Test func entriesReturningDeviceIsNormalAgain() {
        let p = [dev("a", "USB Camera")]
        let e = InputDeviceChoice.entries(pickable: p, selection: "a", defaultUID: nil, lastKnownName: "USB Camera")
        #expect(e == [InputDeviceEntry(uid: "a", label: "USB Camera", isConnected: true)])
    }

    // MARK: Start check

    @Test func resolveReturnsDeviceWithCurrentObjectID() throws {
        let list = [dev("a", "USB Camera", id: 77)]
        let found = try InputDeviceChoice.resolve(uid: "a", name: "USB Camera", in: list)
        #expect(found.objectID == 77)
    }

    @Test func resolveMissingDeviceThrowsNotConnectedWithName() {
        #expect(throws: InputSelectionError.notConnected(name: "USB Camera")) {
            try InputDeviceChoice.resolve(uid: "a", name: "USB Camera", in: [dev("b", "Other")])
        }
    }

    @Test func resolveDeviceWithoutInputsThrowsNotConnected() {
        #expect(throws: InputSelectionError.notConnected(name: "Out")) {
            try InputDeviceChoice.resolve(uid: "a", name: "Out", in: [dev("a", "Out", inputs: 0)])
        }
    }

    @Test func resolveOwnAggregateUIDThrowsNotConnected() {
        let uid = InputDeviceChoice.ownAggregateUIDPrefix + "1"
        #expect(throws: InputSelectionError.notConnected(name: "x")) {
            try InputDeviceChoice.resolve(uid: uid, name: "x", in: [dev(uid, "earshot capture", inputs: 2)])
        }
    }

    @Test func resolveNilThrowsNoneSelected() {
        #expect(throws: InputSelectionError.noneSelected) {
            try InputDeviceChoice.resolve(uid: nil, name: nil, in: [dev("a", "A")])
        }
    }

    @Test func resolveWithoutNameSaysTheChosenInput() {
        #expect(throws: InputSelectionError.notConnected(name: "the chosen input")) {
            try InputDeviceChoice.resolve(uid: "a", name: nil, in: [])
        }
    }

    @Test func selectionErrorTextsAreExact() {
        #expect(InputSelectionError.noneSelected.description == "Choose an input device, then press Start.")
        let text = InputSelectionError.notConnected(name: "USB Camera").description
        #expect(text == "The input \"USB Camera\" is not connected. Connect it or choose another input, then press Start. Nothing was recorded.")
        #expect(!text.contains("\u{2014}"))
    }

    // MARK: Report

    private let devices = CaptureDevices(input: "USB Camera", output: "External Headphones", clock: "USB Camera")

    @Test func callCombinedLines() {
        let lines = devices.lines(mode: .call, clocking: .combined)
        #expect(lines.map(\.key) == ["near input", "output", "aggregate clock"])
        #expect(lines.map(\.value) == ["USB Camera", "External Headphones", "USB Camera"])
    }

    @Test func callSeparateHasNoClockLine() {
        let lines = devices.lines(mode: .call, clocking: .separate)
        #expect(lines.map(\.key) == ["near input", "output"])
    }

    @Test func inPersonSaysRoomInput() {
        let lines = devices.lines(mode: .inPerson, clocking: .combined)
        #expect(lines.map(\.key) == ["room input", "output"])
    }

    @Test func combinedWithoutClockSaysNotReported() {
        let d = CaptureDevices(input: "A", output: "B", clock: nil)
        #expect(d.lines(mode: .call, clocking: .combined).last == .init(key: "aggregate clock", value: "not reported"))
    }

    @Test func clockNameFindsDeviceName() {
        #expect(CaptureDevices.clockName(mainSubDeviceUID: "a", devices: [dev("a", "USB Camera")]) == "USB Camera")
    }

    @Test func clockNameNilIsNotReported() {
        #expect(CaptureDevices.clockName(mainSubDeviceUID: nil, devices: []) == "not reported")
    }

    @Test func clockNameUnknownUIDIsNotPrinted() {
        let name = CaptureDevices.clockName(mainSubDeviceUID: "00-11-22-AA:input", devices: [dev("a", "A")])
        #expect(name == "a device not in the device list")
        #expect(!name.contains("00-11-22"))
    }

    @Test func clockNameNeverMatchesOwnAggregate() {
        let uid = InputDeviceChoice.ownAggregateUIDPrefix + "9"
        let name = CaptureDevices.clockName(mainSubDeviceUID: uid, devices: [dev(uid, "earshot capture", inputs: 2)])
        #expect(name == "a device not in the device list")
    }

    @Test func deviceLinesRenderInHeaderOrder() {
        let header = [CaptureSpikeReport.Line(key: "app", value: "0.1.0"), .init(key: "macOS", value: "26")]
            + devices.lines(mode: .call, clocking: .combined)
        let text = CaptureSpikeReport(mode: .call, clocking: .combined, header: header).render()
        let lines = text.split(separator: "\n").map(String.init)
        #expect(Array(lines.prefix(7)) == [
            "earshot capture spike", "app: 0.1.0", "macOS: 26", "near input: USB Camera",
            "output: External Headphones", "aggregate clock: USB Camera", "mode: call",
        ])
    }
}
