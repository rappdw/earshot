import Foundation
import Testing
import EarshotCore

struct MeetingBundleCollisionTests {
    private static let f = BundleFixtures.folderName

    private func makeDirectory(_ root: MeetingsRoot, _ context: MeetingContext, _ name: String) throws {
        try FileManager.default.createDirectory(
            at: root.folder(for: context).appendingPathComponent(name), withIntermediateDirectories: true)
    }

    @Test func collisionIsReportedAndNothingChanges() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            let first = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            let before = try BundleFixtures.snapshot(w.root.url)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            }
            #expect(error == .collision(existing: first.folder.url))
            #expect(try BundleFixtures.snapshot(w.root.url) == before)
        }
    }

    @Test func collisionInAnotherContextIsReported() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            let first = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .personal)
            let before = try BundleFixtures.snapshot(w.root.url)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            }
            #expect(error == .collision(existing: first.folder.url))
            #expect(try BundleFixtures.snapshot(w.root.url) == before)
        }
    }

    @Test func collisionInTheRootItselfIsReported() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: nil)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            }
            if case .collision? = error {} else { Issue.record("got \(String(describing: error))") }
        }
    }

    @Test func keepBothUsesNextFreeName() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            let first = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            let firstFiles = try BundleFixtures.snapshot(first.folder.url)
            let second = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business,
                                                        onCollision: .keepBoth)
            let third = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business,
                                                       onCollision: .keepBoth)
            #expect(second.folder.name == "\(Self.f)-2")
            #expect(third.folder.name == "\(Self.f)-3")
            #expect(second.renamedFrom == Self.f)
            #expect(third.renamedFrom == Self.f)
            #expect(try BundleFixtures.snapshot(first.folder.url) == firstFiles)
            #expect(try BundleFixtures.snapshot(second.folder.url) == firstFiles)
            #expect(try BundleAssertions.fileNames(w.root.folder(for: .business)).filter { $0.hasPrefix(".") }.isEmpty)
        }
    }

    @Test func keepBothWithoutCollisionKeepsTheName() throws {
        try BundleFixtures.withWorld { w in
            let result = try MeetingBundle.importBundle(DataByteSource(try BundleAssertions.exportedBytes(w)),
                                                        into: w.root, context: .business, onCollision: .keepBoth)
            #expect(result.folder.name == Self.f)
            #expect(result.renamedFrom == nil)
        }
    }

    @Test func keepBothWithoutSlug() throws {
        try BundleFixtures.withWorld { w in
            let plain = try BundleFixtures.meeting(in: w.dir.appendingPathComponent("plain"), name: "2026-11-28_090000")
            let bundle = try BundleAssertions.exportedBytes(w, source: plain)
            try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            let second = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business,
                                                        onCollision: .keepBoth)
            #expect(second.folder.name == "2026-11-28_090000_2")
            #expect(second.renamedFrom == "2026-11-28_090000")
        }
    }

    @Test func keepBothSkipsNamesTakenElsewhere() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            try makeDirectory(w.root, .personal, "\(Self.f)-2")
            let result = try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business,
                                                        onCollision: .keepBoth)
            #expect(result.folder.name == "\(Self.f)-3")
        }
    }

    @Test func keepBothRunsOut() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            try makeDirectory(w.root, .business, Self.f)
            for n in 2...99 { try makeDirectory(w.root, .business, "\(Self.f)-\(n)") }
            let before = try BundleFixtures.snapshot(w.root.url)
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business,
                                               onCollision: .keepBoth)
            }
            #expect(error == .nameTaken(Self.f))
            #expect(try BundleFixtures.snapshot(w.root.url) == before)
        }
    }

    @Test func aFileOfTheSameNameCountsAsTaken() throws {
        try BundleFixtures.withWorld { w in
            let bundle = try BundleAssertions.exportedBytes(w)
            try FileManager.default.createDirectory(at: w.root.folder(for: .business), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: w.root.folder(for: .business).appendingPathComponent(Self.f))
            let error = BundleAssertions.bundleError {
                try MeetingBundle.importBundle(DataByteSource(bundle), into: w.root, context: .business)
            }
            if case .collision? = error {} else { Issue.record("got \(String(describing: error))") }
        }
    }
}
