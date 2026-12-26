import AppKit
import ScreenCaptureKit

/// Takes pictures of a window or a display that the user picks in the window of macOS. That needs no permission.
@MainActor @Observable final class ScreenPicture: NSObject, SCContentSharingPickerObserver {
    /// True once a window was picked; the next pictures come from the same one.
    private(set) var hasChoice = false
    @ObservationIgnored private var filter: SCContentFilter?
    @ObservationIgnored private var waiting: CheckedContinuation<Handover?, any Error>?

    /// The picture as PNG; nil when the user picked nothing.
    func take(choosing: Bool = false) async throws -> Data? {
        if choosing || filter == nil {
            guard let chosen = try await choose() else { return nil }
            filter = chosen
            hasChoice = true
        }
        guard let filter else { return nil }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        do {
            let picture = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])
        } catch {
            // The window may be closed by now. The next try asks again.
            forget()
            throw error
        }
    }

    func forget() {
        filter = nil
        hasChoice = false
    }

    private func choose() async throws -> SCContentFilter? {
        finish(.success(nil))
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        return try await withCheckedThrowingContinuation {
            waiting = $0
            picker.present()
        }?.filter
    }

    private func finish(_ result: Result<Handover?, any Error>) {
        guard let waiting else { return }
        self.waiting = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        waiting.resume(with: result)
    }

    /// `SCContentFilter` is not marked as safe to hand over, but nobody else keeps this one.
    private struct Handover: @unchecked Sendable { let filter: SCContentFilter }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        let handover = Handover(filter: filter)
        Task { @MainActor in finish(.success(handover)) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in finish(.success(nil)) }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor in finish(.failure(error)) }
    }
}
