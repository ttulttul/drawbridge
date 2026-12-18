import AppKit
import DrawbridgeCore
import SwiftUI

@MainActor
package final class PickerPanel: NSPanel {
    private let model: PickerModel

    package init(model: PickerModel) {
        self.model = model
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isRestorable = false
        isMovableByWindowBackground = true
        animationBehavior = .none
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        title = "Drawbridge"
    }

    package override var canBecomeKey: Bool { true }

    package func show(_ stage: PickerStage) {
        setStage(stage)
        if !isVisible {
            center()
            makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    package func setStage(_ stage: PickerStage) {
        model.stage = stage
        model.hovered = nil
        let host = NSHostingView(rootView: PickerView(model))
        let size = host.fittingSize
        let top = frame.maxY
        contentView = host
        setContentSize(size)
        if isVisible {
            setFrameTopLeftPoint(NSPoint(x: frame.minX, y: top))
        }
        invalidateShadow()
    }

    package override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.control, .command, .option, .shift]).isEmpty
        else { return super.performKeyEquivalent(with: event) }
        switch event.keyCode {
        case 53: model.cancel()
        case 125: model.move(1)
        case 126: model.move(-1)
        case 36, 76: if !event.isARepeat { model.confirm() }
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    package override func cancelOperation(_ sender: Any?) { model.cancel() }
}
