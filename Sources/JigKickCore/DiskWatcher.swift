import DiskArbitration
import Foundation

/// Calls `onChange` (on the main queue, debounced) whenever a disk appears or disappears.
public final class DiskWatcher {
    private let session: DASession
    private let onChange: () -> Void
    private var pending: DispatchWorkItem?

    public init?(onChange: @escaping () -> Void) {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return nil }
        self.session = session
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: DADiskAppearedCallback = { _, context in
            guard let context else { return }
            Unmanaged<DiskWatcher>.fromOpaque(context).takeUnretainedValue().changed()
        }
        DARegisterDiskAppearedCallback(session, nil, callback, context)
        DARegisterDiskDisappearedCallback(session, nil, callback, context)
        DASessionSetDispatchQueue(session, .main)
    }

    deinit {
        DASessionSetDispatchQueue(session, nil)
    }

    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }
}
