import Foundation
import Testing
import EarshotCore

struct MeetingBundleContextTests {
    private let withContext = Data("{\n  \"title\": \"Weekly sync\",\n  \"mode\": \"in-person\",\n  \"context\": \"personal\"\n}\n".utf8)

    private func exportBundle(_ w: BundleFixtures.World, record: Data?) throws {
        if let record { try record.write(to: w.source.fileURL("meeting.json")) }
        try MeetingBundle.export(w.source, includeAudio: false, to: w.export)
    }

    @Test func bundleCarriesContext() throws {
        try BundleFixtures.withWorld { w in
            try exportBundle(w, record: withContext)
            let contents = try MeetingBundle.inspect(at: w.export)
            #expect(contents.record.context == .personal)
            let result = try MeetingBundle.importBundle(at: w.export, into: w.root, context: .business)
            #expect(try Data(contentsOf: result.folder.fileURL("meeting.json")) == withContext)
            #expect(result.folder.url.deletingLastPathComponent().lastPathComponent == "business")
        }
    }

    @Test func previewCarriesContext() throws {
        try BundleFixtures.withWorld { w in
            let importer = MacBundleImporter(root: w.root.url, timeZone: TimeZone(identifier: "UTC")!)
            try exportBundle(w, record: withContext)
            guard case .success(let preview) = importer.preview(w.export) else { Issue.record("no preview"); return }
            #expect(preview.context == .personal)
            try FileManager.default.removeItem(at: w.export)
            try exportBundle(w, record: BundleFixtures.contents(of: "meeting.json"))
            guard case .success(let plain) = importer.preview(w.export) else { Issue.record("no preview"); return }
            #expect(plain.context == nil)
        }
    }

    @Test func presetPrefersBundleContext() {
        for fallback in [MeetingContext.business, .personal, nil] {
            let settings = EarshotSettings(defaultContext: fallback)
            #expect(MacBundleImporter.defaultDestination(settings, bundleContext: .personal) == .context(.personal))
            #expect(MacBundleImporter.defaultDestination(settings, bundleContext: .business) == .context(.business))
            #expect(MacBundleImporter.defaultDestination(settings, bundleContext: nil) == RecordingDestination(fallback))
        }
    }
}
