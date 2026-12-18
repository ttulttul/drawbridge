import AppKit
import DrawbridgeCore
import DrawbridgeUI
import SwiftUI

// No preview code, test credentials, or command-line overrides go into the host executable.
@main @MainActor
struct Preview {
    static let examples = [
        Account(title: "AWS Production", subtitle: "ken@example.com", vault: "Personal"),
        Account(title: "AWS Development", subtitle: "developer@example.com", vault: "Personal"),
        Account(title: "AWS Testing", subtitle: "testing@example.com", vault: "Personal"),
    ]

    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = PickerModel(
            origin: Origin("https://console.aws.amazon.com")!,
            stage: .choosing(examples))
        if CommandLine.arguments.count == 3 {
            let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            switch CommandLine.arguments[1] {
            case "--check":
                do { try checkPanel(model, folder: folder) } catch {
                    print("Panel check failed", error)
                    exit(1)
                }
            case "--icons":
                for pixels in [16, 32, 48, 64, 128, 256, 512, 1024] {
                    let size = CGFloat(pixels)
                    try save(
                        DrawbridgeMark().frame(width: size, height: size),
                        folder, "icon-\(pixels)")
                }
            default: exit(2)
            }
            return
        }
        let panel = PickerPanel(model: model)
        model.cancel = { exit(0) }
        model.pick = { _ in
            panel.show(
                .message("Preview complete", "No Touch ID or 1Password access was requested."))
        }
        Task { panel.show(.choosing(examples)) }
        app.run()
    }

    static func save(_ view: some View, _ folder: URL, _ name: String) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.cgImage,
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
    }
}
