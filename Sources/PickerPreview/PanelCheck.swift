import AppKit
import DrawbridgeCore
import DrawbridgeUI

extension Preview {
    enum Problem: Error {
        case capture, layout
        case key(UInt16)
    }

    static func checkPanel(_ model: PickerModel, folder: URL) throws {
        let panel = PickerPanel(model: model)
        func snapshot(_ name: String) throws {
            guard let view = panel.contentView else { throw Problem.capture }
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { throw Problem.capture }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:])
            else { throw Problem.capture }
            try data.write(to: folder.appendingPathComponent(name + ".png"))
        }
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.setStage(.choosing(examples))
        try snapshot("picker-dark")
        panel.appearance = NSAppearance(named: .aqua)
        panel.setStage(.choosing(examples))
        guard panel.frame.width == 534, (320...340).contains(panel.frame.height)
        else { throw Problem.layout }
        try snapshot("picker")

        var selected: Int?
        var cancelled = false
        model.pick = { selected = $0 }
        model.cancel = { cancelled = true }
        func key(_ code: UInt16, text: String) throws {
            guard
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                    windowNumber: panel.windowNumber, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
                )
            else { throw Problem.key(code) }
            panel.sendEvent(event)
        }
        try key(125, text: "\u{F701}")
        guard model.selected == 1 else { throw Problem.key(125) }
        try key(125, text: "\u{F701}")
        try key(125, text: "\u{F701}")
        guard model.selected == 2 else { throw Problem.key(125) }
        try key(126, text: "\u{F700}")
        guard model.selected == 1 else { throw Problem.key(126) }
        try key(36, text: "\r")
        guard selected == 1 else { throw Problem.key(36) }
        try key(53, text: "\u{1b}")
        guard cancelled else { throw Problem.key(53) }
        panel.setStage(.finding)
        guard panel.frame.height < 160 else { throw Problem.layout }
        panel.setStage(.authorizing(examples[0]))
        guard (190...230).contains(panel.frame.height) else { throw Problem.layout }
        try snapshot("single")
        panel.setStage(
            .message(
                "No matching logins",
                "Add this exact HTTPS website to a Login in 1Password, then try again."))
        try snapshot("no-match")
        panel.setStage(.choosing(Array(repeating: examples, count: 4).flatMap { $0 }))
        guard (430...470).contains(panel.frame.height) else { throw Problem.layout }

        let domain = String(repeating: String(repeating: "m", count: 60) + ".", count: 4)
        let origin = Origin("https://" + domain + "test:8443")!
        let long = PickerPanel(model: PickerModel(origin: origin))
        long.setStage(.choosing(examples))
        guard long.frame.width == 534, long.frame.height > 450 else { throw Problem.layout }
        print("PASS AppKit panel geometry, long origins, account limits and key events")
    }
}
