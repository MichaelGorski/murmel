import AppKit
import SwiftUI
import Testing
@testable import Murmel

/// Draws a view. With MURMEL_SNAPSHOTS set to a folder, the picture is saved there to look at.
@MainActor func snapshot(_ name: String, size: CGSize? = nil, dark: Bool = false, _ view: some View) async throws {
    let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
    host.frame.size = size ?? host.fittingSize
    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    window.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(200))
    let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: picture)
    window.close()
    #expect(picture.pixelsWide > 0)
    if let folder = ProcessInfo.processInfo.environment["MURMEL_SNAPSHOTS"] {
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}

@MainActor @Test func pillShowsEveryState() async throws {
    let model = PillModel()
    for step in 0..<18 { model.add(level: abs(sin(Float(step)))) }
    for (name, content) in [
        ("pill-hold", PillContent.recording(handsFree: false)), ("pill-tap", .recording(handsFree: true)),
        ("pill-working", .working), ("pill-message", .message("Copied. Press ⌘V")),
    ] {
        model.content = content
        try await snapshot(name, PillView(model: model).background(.gray.opacity(0.3)))
    }
}

@MainActor @Test func permissionsFitTheWindow() async throws {
    try await snapshot("permissions", PermissionsView())
}
