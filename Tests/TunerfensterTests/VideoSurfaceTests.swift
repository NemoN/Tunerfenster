import AppKit
import SwiftUI
import XCTest
@testable import Tunerfenster

final class VideoSurfaceTests: XCTestCase {
    @MainActor private func workspaceWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @MainActor func testTransientGuidePreviewDoesNotLeaveLiveVideoDetached() throws {
        let window = workspaceWindow()
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let canvas = VideoCanvas()
        let tv = VideoHost(canvas: canvas)
        tv.frame = content.bounds
        content.addSubview(tv)
        let preview = VideoHost(canvas: canvas)
        XCTAssertTrue(canvas.superview === tv)
        preview.frame = NSRect(x: 0, y: 0, width: 320, height: 180)
        content.addSubview(preview)
        XCTAssertTrue(canvas.superview === preview)
        preview.removeFromSuperview()
        XCTAssertTrue(canvas.superview === tv)
        XCTAssertTrue(canvas.window === window)
        XCTAssertEqual(canvas.frame, tv.bounds)
    }

    private struct GuideTransition: View {
        @ObservedObject var monitor: Monitor
        let tuner: Tuner
        let controller: PlaybackWindow
        var body: some View {
            Group {
                if monitor.viewingMode == .epg {
                    GuideLiveSplitView(timeline: { Color.gray }, details: { Color.blue },
                        video: AnyView(GuideLivePreview(tuner: tuner, monitor: monitor,
                            playback: monitor.player(for: tuner.id), stop: {}, openTV: {})))
                } else {
                    GeometryReader { _ in
                        TVWorkspace(monitor: monitor, channelSearch: controller.channelDrawer.channelSearch,
                            tuner: tuner, serverID: "test", contentInset: 10, externalChannels: true,
                            choosingChannel: .constant(false), togglePause: {})
                    }
                }
            }.environmentObject(controller)
        }
    }

    @MainActor func testVideoCanvasFollowsTVAndGuideTransitions() async throws {
        let window = workspaceWindow()
        let monitor = Monitor()
        defer { window.close(); monitor.shutdown() }
        let tuner = Tuner(input: Input(uuid: "A", input: "A"),
                          previews: [Preview(id: 1, title: "Test", path: "stream/service/A", sourceState: "")],
                          hasEPG: true, unresolvedTV: false)
        monitor.tuners = [tuner]
        monitor.connected = true
        monitor.setViewingMode(.tv)
        let canvas = monitor.player(for: tuner.id).canvas
        let output = NSView(frame: canvas.bounds)
        output.autoresizingMask = [.width, .height]
        canvas.addSubview(output)
        let host = NSHostingView(rootView: GuideTransition(monitor: monitor, tuner: tuner, controller: PlaybackWindow()))
        host.sizingOptions = []
        window.contentView = host
        window.orderFront(nil)
        for mode in [ViewingMode.tv, .epg, .tv, .epg, .tv] {
            monitor.setViewingMode(mode)
            for _ in 0..<50 {
                host.layoutSubtreeIfNeeded()
                let width = output.visibleRect.width
                if output.window === window, mode == .tv ? width > 600 : (100...500).contains(width) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(canvas.window === window, "Video detached in \(mode)")
            XCTAssertFalse(canvas.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(output.frame, canvas.bounds)
            XCTAssertFalse(output.visibleRect.isEmpty)
            if mode == .tv { XCTAssertGreaterThan(canvas.bounds.width, 600) }
            else { XCTAssertTrue((100...500).contains(canvas.bounds.width)) }
        }
    }

    @MainActor func testMenuMiniPlayerFollowsTheSelectedTunerAndReusesItsPlayer() throws {
        _ = NSApplication.shared
        let main = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 460),
                            styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.makeKeyAndOrderFront(nil)
        let controller = PlaybackWindow(), monitor = Monitor()
        controller.attach(main)
        defer { controller.detach(); main.close(); monitor.shutdown() }
        let tuners = ["A", "B"].map { id in
            Tuner(input: Input(uuid: id, input: id),
                  previews: [Preview(id: 1, title: id, path: "stream/service/" + id, sourceState: "")],
                  hasEPG: false, unresolvedTV: false)
        }
        monitor.tuners = tuners
        monitor.connected = true
        monitor.setViewingMode(.tv, tvTunerID: "A")
        XCTAssertTrue(controller.openMenuMiniPlayer(on: monitor))
        let first = try XCTUnwrap(controller.miniPlayer)
        XCTAssertTrue(controller.openMenuMiniPlayer(on: monitor))
        XCTAssertTrue(controller.miniPlayer === first)
        monitor.setViewingMode(.tv, tvTunerID: "B")
        XCTAssertTrue(controller.openMenuMiniPlayer(on: monitor))
        let second = try XCTUnwrap(controller.miniPlayer)
        XCTAssertFalse(first.isVisible)
        XCTAssertEqual(second.title, "B")
        XCTAssertTrue(second.playback === monitor.player(for: "B"))
        controller.closeMenuMiniPlayer()
        XCTAssertFalse(second.isVisible)
        XCTAssertNil(controller.miniPlayer)
    }

    @MainActor func testMiniPlayerRetainsCanvasWhenTheTVSurfaceIsRebuilt() {
        let window = workspaceWindow()
        defer { window.close() }
        let canvas = VideoCanvas()
        let original = VideoHost(canvas: canvas)
        window.contentView?.addSubview(original)
        let mini = NSView(frame: NSRect(x: 0, y: 0, width: 384, height: 216))
        canvas.showInMiniPlayer(mini)
        XCTAssertTrue(canvas.superview === mini)
        let replacement = VideoHost(canvas: canvas)
        replacement.frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        window.contentView?.addSubview(replacement)
        replacement.layoutSubtreeIfNeeded()
        XCTAssertTrue(canvas.superview === mini)
        XCTAssertEqual(canvas.frame, mini.bounds)
        canvas.leaveMiniPlayer(mini)
        XCTAssertTrue(canvas.superview === replacement)
        XCTAssertEqual(canvas.frame, replacement.bounds)
        XCTAssertTrue(original.subviews.isEmpty)
    }

    @MainActor func testMiniPlayerUsesTheTVPlayerAndRestoresItsWindow() throws {
        _ = NSApplication.shared
        let main = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 460),
                            styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.makeKeyAndOrderFront(nil)
        let controller = PlaybackWindow()
        controller.attach(main)
        defer { controller.detach(); main.close() }
        let monitor = Monitor()
        let tuner = Tuner(input: Input(uuid: "A", input: "A"),
                          previews: [Preview(id: 1, title: "Test TV", path: "stream/service/A", sourceState: "")],
                          hasEPG: false, unresolvedTV: false)
        monitor.tuners = [tuner]
        monitor.connected = true
        controller.openMiniPlayer(monitor: monitor, tuner: tuner)
        XCTAssertNil(controller.miniPlayer)
        monitor.setViewingMode(.tv)
        let playback = monitor.player(for: tuner.id)
        controller.setLivePlayback(playback)
        let tv = VideoHost(canvas: playback.canvas)
        main.contentView = tv
        let frame = main.frame
        let audio = monitor.audioID
        controller.openMiniPlayer(monitor: monitor, tuner: tuner)
        let panel = try XCTUnwrap(controller.miniPlayer)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.title, "Test TV")
        XCTAssertTrue(panel.playback === playback)
        XCTAssertTrue(playback.canvas.window === panel)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertTrue(panel.collectionBehavior.contains([.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]))
        XCTAssertEqual(monitor.audioID, audio)
        let content = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(content.layer?.cornerRadius, 4)
        XCTAssertEqual(content.layer?.masksToBounds, true)
        XCTAssertTrue(panel.canBecomeKey)

        content.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(playback.canvas.superview as? VideoHost)
        let sourceFrame = playback.canvas.frame
        let start = panel.frame
        panel.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: panel))
        host.viewWillStartLiveResize()
        for widthDelta: CGFloat in [96, 96, -28, 64] {
            let proposed = NSSize(width: start.width + widthDelta, height: start.height)
            let resized = panel.windowWillResize(panel, to: proposed)
            panel.setFrame(NSRect(origin: start.origin, size: resized), display: false)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.frame.width, proposed.width, accuracy: 1)
            XCTAssertEqual(playback.canvas.frame, sourceFrame)
            let hostLayer = try XCTUnwrap(host.layer)
            let scale = CATransform3DGetAffineTransform(hostLayer.sublayerTransform)
            XCTAssertEqual(sourceFrame.width * scale.a, host.bounds.width, accuracy: 1)
            XCTAssertEqual(sourceFrame.height * scale.d, host.bounds.height, accuracy: 1)
        }
        host.viewDidEndLiveResize()
        panel.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: panel))
        XCTAssertEqual(playback.canvas.frame.width, host.bounds.width, accuracy: 1)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(host.layer).sublayerTransform))
        XCTAssertEqual(playback.canvas.bounds.width / playback.canvas.bounds.height, 16.0 / 9, accuracy: 0.01)
        let verticalResize = panel.windowWillResize(panel, to: NSSize(width: panel.frame.width, height: panel.frame.height - 18))
        XCTAssertEqual(verticalResize.width, panel.frame.width - 32, accuracy: 1)

        controller.openMiniPlayer(monitor: monitor, tuner: tuner)
        XCTAssertTrue(controller.miniPlayer === panel)
        let close = try XCTUnwrap(content.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first)
        close.performClick(nil)
        XCTAssertNil(controller.miniPlayer)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(main.isVisible)
        XCTAssertTrue(playback.canvas.superview === tv)
        XCTAssertEqual(monitor.audioID, audio)
        XCTAssertEqual(main.frame, frame)
    }

    @MainActor func testMiniPlayerKeepsItsCanvasAndAudioWhenTheGuideOpens() throws {
        _ = NSApplication.shared
        let main = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 460),
                            styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.makeKeyAndOrderFront(nil)
        let controller = PlaybackWindow()
        controller.attach(main)
        let monitor = Monitor()
        defer { controller.detach(); main.close(); monitor.shutdown() }
        let tuner = Tuner(input: Input(uuid: "A", input: "A"),
                          previews: [Preview(id: 1, title: "Test TV", path: "stream/service/A", sourceState: "")],
                          hasEPG: false, unresolvedTV: false)
        monitor.tuners = [tuner]
        monitor.connected = true
        monitor.setViewingMode(.tv)
        let playback = monitor.player(for: tuner.id)
        let revision = playback.streamRevision
        controller.setLiveContext(.init(playback: playback, mode: .tv))
        controller.openMiniPlayer(monitor: monitor, tuner: tuner)
        let panel = try XCTUnwrap(controller.miniPlayer)

        monitor.setViewingMode(.epg)
        let guideID = try XCTUnwrap(monitor.guidePreviewID)
        controller.setLiveContext(.init(playback: monitor.player(for: guideID), mode: .epg))

        XCTAssertTrue(controller.miniPlayer === panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(playback.canvas.window === panel)
        XCTAssertEqual(monitor.audioID, guideID)
        XCTAssertEqual(monitor.playbackTuners.map(\.id), [guideID])
        XCTAssertEqual(playback.streamRevision, revision)

        let guideVideo = VideoHost(canvas: playback.canvas)
        main.contentView = guideVideo
        panel.performClose(nil)
        XCTAssertNil(controller.miniPlayer)
        XCTAssertTrue(playback.canvas.superview === guideVideo)
        XCTAssertEqual(monitor.viewingMode, .epg)
    }

    @MainActor func testRestartRestoresOpenMiniPlayerWhenItsStreamBecomesAvailable() async throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("A screen is required for the mini-player") }
        let suite = "MiniPlayerRestore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let connection = Connection(address: "http://tvheadend.test:9981", username: "", password: "")
        let profile = ServerProfile(connection: connection)
        let tuner = Tuner(input: Input(uuid: "A", input: "A"),
                          previews: [Preview(id: 1, title: "Test TV", path: "stream/service/A", sourceState: "")],
                          hasEPG: false, unresolvedTV: false)
        let other = Tuner(input: Input(uuid: "B", input: "B"), previews: tuner.previews, hasEPG: false, unresolvedTV: false)

        func makeMonitor() -> Monitor {
            let monitor = Monitor(selectionStore: SelectionStore(defaults: defaults), preferences: defaults)
            monitor.connection = connection
            monitor.loadSelections(for: connection)
            return monitor
        }
        func makeFleet(_ monitor: Monitor) -> ServerFleet {
            ServerFleet(store: ServerProfileStore(defaults: defaults), nodes: [.init(profile: profile, monitor: monitor)],
                        activeID: profile.id, persistSelection: { _ in })
        }
        func makeWindow() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 460),
                                  styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            return window
        }

        for mode: ViewingMode in [.tv, .epg] {
            let originalWindow = makeWindow()
            let original = PlaybackWindow(defaults: defaults)
            let firstMonitor = makeMonitor(), firstFleet = makeFleet(firstMonitor)
            original.attach(originalWindow)
            firstMonitor.tuners = [tuner, other]
            firstMonitor.connected = true
            firstFleet.setMode(.tv, tvTunerID: tuner.id)
            let firstPlayback = firstMonitor.player(for: tuner.id)
            original.setLiveContext(.init(playback: firstPlayback, mode: .tv))
            original.openMiniPlayer(monitor: firstMonitor, tuner: tuner)
            XCTAssertNotNil(original.miniPlayer)
            if mode == .epg {
                firstFleet.setMode(.epg)
                original.setLiveContext(.init(playback: firstPlayback, mode: .epg))
            }
            original.detach()
            originalWindow.close()
            firstMonitor.shutdown()

            let window = makeWindow()
            let restored = PlaybackWindow(defaults: defaults)
            let monitor = makeMonitor(), fleet = makeFleet(monitor)
            defer { restored.detach(); window.close(); monitor.shutdown() }
            XCTAssertEqual(monitor.viewingMode, mode)
            restored.restoreMiniPlayer(using: fleet)
            restored.attach(window)
            monitor.tuners = [other]
            monitor.connected = true
            monitor.ensureTVSelection()
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertNil(restored.miniPlayer)

            monitor.tuners = [other, tuner]
            monitor.ensureTVSelection()
            for _ in 0..<20 {
                if restored.miniPlayer != nil { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let panel = try XCTUnwrap(restored.miniPlayer)
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(panel.playback === monitor.player(for: tuner.id))
            XCTAssertEqual(monitor.viewingMode, mode)
            if mode == .epg {
                XCTAssertEqual(fleet.guideTile?.tuner.id, tuner.id)
                XCTAssertTrue(window.isVisible)
            }

            panel.performClose(nil)
            restored.detach()
            let afterClosing = PlaybackWindow(defaults: defaults)
            afterClosing.attach(window)
            afterClosing.restoreMiniPlayer(using: fleet)
            XCTAssertNil(afterClosing.miniPlayer)
            afterClosing.detach()
        }
    }

    @MainActor func testVideoFullScreenRestoresTheWindowToolbar() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("A screen is required for the video full-screen transition") }
        let window = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 640, height: 360),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let toolbar = NSToolbar(identifier: "VideoSurfaceTests.\(UUID().uuidString)")
        window.toolbar = toolbar
        window.makeKeyAndOrderFront(nil)
        let controller = PlaybackWindow()
        controller.attach(window)
        controller.videoAvailable = true
        defer { controller.detach(); window.close() }
        controller.toggleFullScreen()
        XCTAssertTrue(controller.fullScreen)
        toolbar.isVisible = false
        controller.toggleFullScreen()
        XCTAssertFalse(controller.fullScreen)
        XCTAssertNotNil(window.toolbar)
        XCTAssertTrue(toolbar.isVisible)
        XCTAssertTrue(window.styleMask.contains(.titled))
    }

    @MainActor func testMiniPlayerDoubleClickAndEscapeKeepTheVideoInTheSamePanel() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("A screen is required for the video full-screen transition") }
        for mode: ViewingMode in [.tv, .epg] {
            let main = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 460),
                                styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
            main.isReleasedWhenClosed = false
            main.makeKeyAndOrderFront(nil)
            let controller = PlaybackWindow()
            let monitor = Monitor()
            defer { controller.detach(); main.close(); monitor.shutdown() }
            controller.attach(main)
            let tuner = Tuner(input: Input(uuid: "A", input: "A"),
                              previews: [Preview(id: 1, title: "Test TV", path: "stream/service/A", sourceState: "")],
                              hasEPG: false, unresolvedTV: false)
            monitor.tuners = [tuner]
            monitor.connected = true
            monitor.setViewingMode(.tv)
            let playback = monitor.player(for: tuner.id)
            controller.setLiveContext(.init(playback: playback, mode: .tv))
            let tv = VideoHost(canvas: playback.canvas)
            main.contentView = tv
            controller.openMiniPlayer(monitor: monitor, tuner: tuner)
            let panel = try XCTUnwrap(controller.miniPlayer)
            let screen = try XCTUnwrap(panel.screen)
            let video = try XCTUnwrap(playback.canvas.superview as? VideoHost)
            let doubleClick = try XCTUnwrap(video.gestureRecognizers.first as? NSClickGestureRecognizer)
            XCTAssertTrue(doubleClick.isEnabled)
            XCTAssertEqual(doubleClick.numberOfClicksRequired, 2)
            panel.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(video.hitTest(NSPoint(x: video.frame.midX, y: video.frame.midY)) === video)
            XCTAssertTrue(video.acceptsFirstMouse(for: nil))

            if mode == .epg {
                monitor.setViewingMode(.epg)
                controller.setLiveContext(.init(playback: playback, mode: .epg))
            }
            let originalMainFrame = main.frame
            let mainWasMiniaturized = main.isMiniaturized
            let mainWasVisible = main.isVisible
            let originalPanelFrame = panel.frame
            let originalCollectionBehavior = panel.collectionBehavior
            let originalPresentation = NSApp.presentationOptions
            let originalAutosave = panel.frameAutosaveName
            let revision = playback.streamRevision
            let audibleTuner = monitor.audioID
            controller.blocked = true
            video.invokeDoubleClick()
            XCTAssertFalse(panel.isVideoFullScreen)
            controller.blocked = false
            video.invokeDoubleClick()

            XCTAssertTrue(controller.miniPlayer === panel)
            XCTAssertTrue(panel.isVideoFullScreen)
            XCTAssertTrue(panel.isVisible)
            XCTAssertFalse(controller.fullScreen)
            XCTAssertEqual(panel.frame, screen.frame)
            XCTAssertEqual(panel.level, .normal)
            XCTAssertEqual(panel.contentView?.layer?.cornerRadius, 0)
            XCTAssertTrue(panel.frameAutosaveName.isEmpty)
            panel.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(video.frame, panel.contentView?.bounds)
            XCTAssertEqual(main.frame, originalMainFrame)
            XCTAssertEqual(main.isMiniaturized, mainWasMiniaturized)
            XCTAssertEqual(main.isVisible, mainWasVisible)
            XCTAssertEqual(monitor.viewingMode, mode)
            XCTAssertEqual(monitor.audioID, audibleTuner)
            XCTAssertEqual(playback.streamRevision, revision)
            XCTAssertTrue(playback.canvas.superview === video)

            let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                      characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                      isARepeat: false, keyCode: 53))
            panel.keyDown(with: escape)
            XCTAssertFalse(panel.isVideoFullScreen)
            XCTAssertTrue(controller.miniPlayer === panel)
            XCTAssertEqual(panel.frame, originalPanelFrame)
            XCTAssertEqual(panel.level, .floating)
            XCTAssertEqual(panel.collectionBehavior, originalCollectionBehavior)
            XCTAssertEqual(panel.contentView?.layer?.cornerRadius, 4)
            XCTAssertEqual(panel.frameAutosaveName, originalAutosave)
            XCTAssertEqual(NSApp.presentationOptions, originalPresentation)
            XCTAssertEqual(main.isMiniaturized, mainWasMiniaturized)
            XCTAssertEqual(main.isVisible, mainWasVisible)
            XCTAssertEqual(monitor.viewingMode, mode)
            XCTAssertTrue(playback.canvas.superview === video)

            video.invokeDoubleClick()
            XCTAssertTrue(panel.isVideoFullScreen)
            video.invokeDoubleClick()
            XCTAssertEqual(panel.frame, originalPanelFrame)
            video.invokeDoubleClick()
            controller.detach()
            XCTAssertFalse(controller.fullScreen)
            XCTAssertNil(controller.miniPlayer)
            XCTAssertEqual(panel.frame, originalPanelFrame)
            XCTAssertEqual(NSApp.presentationOptions, originalPresentation)
        }
    }

    @MainActor func testFullScreenUsesAnOpaqueBlackWindowAndRestoresWindowedAppearance() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .white
        window.isOpaque = false
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        let controller = PlaybackWindow()
        controller.attach(window)
        defer { controller.detach(); window.close() }

        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        XCTAssertTrue(controller.fullScreen)
        XCTAssertEqual(window.backgroundColor, .black)
        XCTAssertTrue(window.isOpaque)
        XCTAssertTrue(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titleVisibility, .hidden)

        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: window)
        XCTAssertFalse(controller.fullScreen)
        XCTAssertEqual(window.backgroundColor, .black)
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        XCTAssertEqual(window.backgroundColor, .white)
        XCTAssertFalse(window.isOpaque)
        XCTAssertFalse(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titleVisibility, .visible)

        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        controller.detach()
        XCTAssertEqual(window.backgroundColor, .white)
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.titleVisibility, .visible)
    }

    @MainActor func testCurrentSurfaceOwnsDoubleClicksAndReplacesItsActionWithoutAddingRecognizers() {
        let window = workspaceWindow()
        defer { window.close() }
        let canvas = VideoCanvas(frame: .zero)
        let original = VideoHost(canvas: canvas)
        window.contentView?.addSubview(original)
        var first = 0, second = 0
        original.setDoubleClickAction { first += 1 }
        original.invokeDoubleClick()
        XCTAssertEqual(first, 1)
        let fullscreen = VideoHost(canvas: canvas)
        window.contentView?.addSubview(fullscreen)
        fullscreen.setDoubleClickAction { second += 1 }
        original.invokeDoubleClick()
        fullscreen.invokeDoubleClick()
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 1)
        fullscreen.setDoubleClickAction { second += 10 }
        fullscreen.invokeDoubleClick()
        XCTAssertEqual(second, 11)
        XCTAssertEqual(fullscreen.gestureRecognizers.count, 1)
        let click = fullscreen.gestureRecognizers.first as? NSClickGestureRecognizer
        XCTAssertEqual(click?.numberOfClicksRequired, 2)
        XCTAssertEqual(click?.buttonMask, 1)
        fullscreen.setDoubleClickAction(nil)
        XCTAssertEqual(click?.isEnabled, false)
    }

    @MainActor func testUnroundedFullscreenSurfaceIsOpaqueClippedAndAvoidsRedundantCanvasResizing() {
        let window = workspaceWindow()
        defer { window.close() }
        let canvas = VideoCanvas(frame: .zero)
        let surface = VideoHost(canvas: canvas)
        window.contentView?.addSubview(surface)
        surface.setCornerRadius(0)
        surface.frame = NSRect(x: 0, y: 0, width: 640.5, height: 360.5)
        surface.layoutSubtreeIfNeeded()
        XCTAssertTrue(surface.isOpaque)
        XCTAssertEqual(surface.layer?.masksToBounds, true)
        XCTAssertTrue(canvas.frame.contains(surface.bounds))
        canvas.postsFrameChangedNotifications = true
        var changes = 0
        let observation = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: canvas, queue: nil) { _ in changes += 1 }
        defer { NotificationCenter.default.removeObserver(observation) }
        surface.needsLayout = true
        surface.layoutSubtreeIfNeeded()
        XCTAssertEqual(changes, 0)
    }

    @MainActor func testOnlyTheCurrentHostResizesTheCanvasDuringAFullScreenTransition() {
        let window = workspaceWindow()
        defer { window.close() }
        let canvas = VideoCanvas(frame: .zero)
        let windowed = VideoHost(canvas: canvas)
        window.contentView?.addSubview(windowed)
        windowed.frame = NSRect(x: 0, y: 0, width: 640, height: 360)
        windowed.layoutSubtreeIfNeeded()
        XCTAssertEqual(canvas.frame, windowed.bounds)

        let fullScreen = VideoHost(canvas: canvas)
        window.contentView?.addSubview(fullScreen)
        fullScreen.frame = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        fullScreen.layoutSubtreeIfNeeded()
        windowed.frame = NSRect(x: 0, y: 0, width: 320, height: 180)
        windowed.needsLayout = true
        windowed.layoutSubtreeIfNeeded()

        XCTAssertTrue(canvas.superview === fullScreen)
        XCTAssertEqual(canvas.frame, fullScreen.bounds)
    }
}
