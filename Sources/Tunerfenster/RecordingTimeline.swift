import AppKit
import SwiftUI

/// Retain AppKit's tracking, keyboard and accessibility behavior with a narrow playhead.
struct RecordingTimeline: NSViewRepresentable {
    enum Style {
        case recording
        case fullScreenRecording
        case timeshift(programmeStartOffset: Double?)

        var usesFineLine: Bool {
            if case .recording = self { return false }
            return true
        }
    }

    @Binding var value: Double
    var maximum: Double
    var enabled: Bool
    var accessibilityTitle = L10n.text("recordingPosition")
    var commercialBreaks: [CommercialBreak] = []
    var style: Style = .recording
    var previewSource: RecordingPreviewSource? = nil
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onEditingEnded: () -> Void

    final class Cell: NSSliderCell {
        var accent = AppAccent.blue
        var commercialBreaks = [CommercialBreak]()
        var style: Style = .recording
        var highlightingTrack = false

        static func progressRect(bar: NSRect, knobCenter: CGFloat) -> NSRect {
            NSRect(x: bar.minX, y: bar.minY, width: max(0, min(bar.width, knobCenter - bar.minX)), height: bar.height)
        }

        override func drawBar(inside rect: NSRect, flipped: Bool) {
            switch style {
            case .timeshift(let start):
                drawFineLine(flipped: flipped, programmeStart: start)
                return
            case .fullScreenRecording:
                drawFineLine(flipped: flipped, programmeStart: nil)
                drawCommercialBreaks(on: fineTrack(flipped: flipped))
                return
            case .recording:
                break
            }
            super.drawBar(inside: rect, flipped: flipped)
            let bar = barRect(flipped: flipped)
            let progress = Self.progressRect(bar: bar, knobCenter: knobRect(flipped: flipped).midX)
            if progress.width > 0 {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).addClip()
                accent.workspace.link.setFill()
                NSBezierPath(rect: progress).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            drawCommercialBreaks(on: bar)
        }

        private func drawCommercialBreaks(on bar: NSRect) {
            guard bar.width > 0 else { return }
            NSColor.systemOrange.setFill()
            for item in commercialBreaks {
                guard let range = item.fractions(duration: maxValue) else { continue }
                let mark = NSRect(x: bar.minX + range.lowerBound * bar.width,
                                  y: bar.midY - max(4, bar.height) / 2,
                                  width: max(1, (range.upperBound - range.lowerBound) * bar.width),
                                  height: max(4, bar.height))
                NSBezierPath(roundedRect: mark, xRadius: 1, yRadius: 1).fill()
            }
        }

        func fineTrack(flipped: Bool) -> NSRect {
            let bar = barRect(flipped: flipped)
            // AppKit reserves half its native knob at each end of the tracking range.
            let inset = super.knobRect(flipped: flipped).width / 2
            let height: CGFloat = highlightingTrack ? 4 : 3
            return NSRect(x: bar.minX + inset, y: bar.midY - height / 2, width: max(0, bar.width - 2 * inset), height: height)
        }

        private func drawFineLine(flipped: Bool, programmeStart: Double?) {
            let track = fineTrack(flipped: flipped)
            guard track.width > 0 else { return }
            let outline = NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2)
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            NSColor.labelColor.withAlphaComponent(0.35).setFill()
            outline.fill()
            accent.workspace.link.withAlphaComponent(isEnabled ? 1 : 0.5).setFill()
            NSBezierPath(rect: Self.progressRect(bar: track, knobCenter: knobRect(flipped: flipped).midX)).fill()
            NSGraphicsContext.restoreGraphicsState()

            if let programmeStart, maxValue > 0, (0...maxValue).contains(programmeStart) {
                let x = track.minX + track.width * programmeStart / maxValue
                NSColor.labelColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: x - 1, y: track.midY - 4, width: 2, height: 8),
                             xRadius: 1, yRadius: 1).fill()
            }
        }

        override func knobRect(flipped: Bool) -> NSRect {
            let rect = super.knobRect(flipped: flipped)
            let bar = barRect(flipped: flipped)
            if style.usesFineLine {
                return NSRect(x: rect.midX - 6, y: bar.midY - 6, width: 12, height: 12)
            }
            return NSRect(x: rect.midX - 4, y: bar.midY - 9, width: 8, height: 18)
        }

        override func drawKnob(_ knobRect: NSRect) {
            if style.usesFineLine {
                (isEnabled ? NSColor.labelColor.withAlphaComponent(1) : .disabledControlTextColor).setFill()
                // Only shrink the visible dot. Keep AppKit's tracking and hit area unchanged.
                NSBezierPath(ovalIn: highlightingTrack ? knobRect : knobRect.insetBy(dx: 2, dy: 2)).fill()
                return
            }
            (isEnabled ? accent.workspace.link : NSColor.disabledControlTextColor).setFill()
            NSBezierPath(roundedRect: knobRect, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    class Control: NSSlider {
        var onEditingEnded: (() -> Void)?
        var onEditingChanged: ((Bool) -> Void)?
        override func mouseDown(with event: NSEvent) {
            let tracking = isEnabled
            if tracking { onEditingChanged?(true) }
            super.mouseDown(with: event)
            if tracking { onEditingEnded?(); onEditingChanged?(false) }
        }
        override func keyDown(with event: NSEvent) {
            super.keyDown(with: event)
            if isEnabled { onEditingEnded?() }
        }
    }

    final class Coordinator: NSObject {
        var parent: RecordingTimeline
        init(_ parent: RecordingTimeline) { self.parent = parent }
        @objc func changed(_ sender: NSSlider) {
            guard (sender as? RecordingScrubSlider)?.isScrubbing != true else { return }
            parent.value = sender.doubleValue
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Control {
        let control = RecordingScrubSlider()
        control.cell = Cell()
        control.sliderType = .linear
        control.isVertical = false
        control.isContinuous = true
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: Control, context: Context) {
        context.coordinator.parent = self
        let scrubber = control as? RecordingScrubSlider
        if case .timeshift = style {
            scrubber?.onScrub = { [weak coordinator = context.coordinator] value in
                coordinator?.parent.value = value
            }
        } else {
            scrubber?.onScrub = nil
        }
        scrubber?.source = previewSource
        if !enabled { scrubber?.cancelScrub() }
        if scrubber?.isScrubbing != true {
            control.minValue = 0
            control.maxValue = max(1, maximum)
            control.doubleValue = max(0, min(control.maxValue, value))
        }
        control.isEnabled = enabled
        if let cell = control.cell as? Cell {
            if cell.accent != context.environment.workspaceAccent {
                cell.accent = context.environment.workspaceAccent
                control.needsDisplay = true
            }
            cell.commercialBreaks = commercialBreaks
            cell.style = style
        }
        control.needsDisplay = true
        control.onEditingEnded = onEditingEnded
        control.onEditingChanged = onEditingChanged
        control.setAccessibilityLabel(accessibilityTitle)
        control.setAccessibilityHelp(commercialBreaks.isEmpty ? nil : L10n.count(commercialBreaks.count, one: "commercialTimelineOne", many: "commercialTimelineHelp"))
    }
}
