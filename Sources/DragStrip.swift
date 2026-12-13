import Cocoa
import SwiftUI
import WebKit
import UserNotifications
import Carbon

/// Lets the (transparent) title-bar area drag the window, since the web view
/// underneath would otherwise swallow the clicks.
final class DragStrip: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: event) }
    }
}
