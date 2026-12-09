import CoreServices
import Foundation

/// Reports changes under one or more folders, as FSEvents sees them: one event per
/// changed directory, 1 second of coalescing, and a note when a watched
/// folder itself is renamed or removed. The only file that imports
/// CoreServices. It reports; EarshotCore's LibraryChanges decides what an
/// event means.
final class FolderWatcher: @unchecked Sendable {
    typealias Event = (path: String, mustScanSubDirs: Bool, dropped: Bool, rootChanged: Bool)

    private let handler: @Sendable ([Event]) -> Void
    private let queue = DispatchQueue(label: "earshot.folder-watcher")
    private let lock = NSLock()
    private var stream: FSEventStreamRef?

    /// One folder. See init?(paths:latency:handler:).
    convenience init?(path: String, latency: Double = 1.0,
                      handler: @escaping @Sendable ([(path: String, mustScanSubDirs: Bool, dropped: Bool, rootChanged: Bool)]) -> Void) {
        self.init(paths: [path], latency: latency, handler: handler)
    }

    /// nil when the stream cannot be created or started. One stream covers all
    /// the folders; a rename or removal of any of them is reported as a
    /// changed root. `handler` is called on the watcher's private serial queue
    /// with Foundation-only values.
    init?(paths: [String], latency: Double = 1.0,
          handler: @escaping @Sendable ([(path: String, mustScanSubDirs: Bool, dropped: Bool, rootChanged: Bool)]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.deliver(count: count, paths: eventPaths, flags: eventFlags)
        }
        let createFlags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, createFlags) else {
            return nil
        }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return nil
        }
        stream = created
    }

    deinit { stop() }

    /// The real path of `path`, as FSEvents reports it (realpath(3)): symlinks
    /// resolved and `/var` shown as `/private/var`. `URL.resolvingSymlinksInPath`
    /// is not enough: it drops a leading `/private`, so a path from it never
    /// equals the paths of the events. Falls back to `path` when it cannot be resolved.
    static func resolvedPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Stop, Invalidate, Release. Safe to call again.
    func stop() {
        let found = lock.withLock { () -> FSEventStreamRef? in
            let current = stream
            stream = nil
            return current
        }
        guard let found else { return }
        FSEventStreamStop(found)
        FSEventStreamInvalidate(found)
        FSEventStreamRelease(found)
    }

    fileprivate func deliver(count: Int, paths: UnsafeMutableRawPointer, flags: UnsafePointer<FSEventStreamEventFlags>) {
        let array = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray
        guard let list = array as? [String] else { return }
        let mustScan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        let userDropped = FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped)
        let kernelDropped = FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped)
        let rootChanged = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
        var events: [Event] = []
        for index in 0..<min(count, list.count) {
            let flag = flags[index]
            events.append((path: list[index],
                           mustScanSubDirs: flag & mustScan != 0,
                           dropped: flag & (userDropped | kernelDropped) != 0,
                           rootChanged: flag & rootChanged != 0))
        }
        if !events.isEmpty { handler(events) }
    }
}
