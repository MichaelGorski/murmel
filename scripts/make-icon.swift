// Draws App/Murmel.icns: a glass marble ("Murmel") with a sound wave inside. Run from the repository: swift scripts/make-icon.swift
import AppKit
import SwiftUI

struct Icon: View {
    private let bars: [CGFloat] = [0.22, 0.46, 0.82, 0.56, 1, 0.62, 0.38, 0.18]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.99), Color(red: 0.86, green: 0.89, blue: 0.93)], startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 10)
            Ellipse().fill(.black.opacity(0.28)).frame(width: 400, height: 60).blur(radius: 26).offset(y: 300)
            marble.frame(width: 590, height: 590)
        }
        .frame(width: 1024, height: 1024)
    }

    private var marble: some View {
        ZStack {
            Circle().fill(
                RadialGradient(
                    colors: [
                        Color(red: 0.36, green: 0.83, blue: 0.86), Color(red: 0.08, green: 0.47, blue: 0.70),
                        Color(red: 0.05, green: 0.16, blue: 0.38),
                    ], center: UnitPoint(x: 0.42, y: 0.68), startRadius: 10, endRadius: 400))
            HStack(spacing: 20) {
                ForEach(bars.indices, id: \.self) { index in
                    Capsule().fill(.white.opacity(0.95)).frame(width: 32, height: 260 * bars[index])
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 8, y: 5)
            // Light from above, as on glass.
            Ellipse()
                .fill(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: 400, height: 200).offset(y: -175)
            Circle().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.55), .black.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 6)
        }
    }
}

@MainActor func draw() throws {
    let set = FileManager.default.temporaryDirectory.appending(path: "Murmel-\(UUID()).iconset")
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: set) }
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: Icon())
            renderer.scale = CGFloat(size * scale) / 1024
            let picture = NSBitmapImageRep(cgImage: renderer.cgImage!)
            try picture.representation(using: .png, properties: [:])!
                .write(to: set.appending(path: "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
        }
    }
    try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "App/Murmel.icns"]).waitUntilExit()
}
try MainActor.assumeIsolated { try draw() }
