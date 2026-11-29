import AppKit
import SwiftUI
import ScreenCaptureKit
import AVFoundation

final class Reader: ObservableObject {
    @Published var script = UserDefaults.standard.string(forKey: "script") ?? "Take a breath and look toward the camera. Your words appear here, one cue at a time." {
        didSet { UserDefaults.standard.set(script, forKey: "script"); prepare() }
    }
    @Published var speed = Double(UserDefaults.standard.integer(forKey: "speed")) {
        didSet { UserDefaults.standard.set(Int(speed), forKey: "speed"); if running { schedule() } }
    }
    @Published var index = 0
    @Published var running = false
    private(set) var cues = [String]()
    private var timer: Timer?
    init() { if !(60...300).contains(speed) { speed = 150 }; prepare() }
    func prepare() {
        pause()
        cues = []
        for line in script.split(whereSeparator: { $0.isNewline }) {
            var phrase = ""
            for word in line.split(whereSeparator: { $0.isWhitespace }) {
                if !phrase.isEmpty && phrase.count + word.count > 48 { cues.append(phrase); phrase = "" }
                if !phrase.isEmpty { phrase += " " }
                phrase += word
            }
            if !phrase.isEmpty { cues.append(phrase) }
        }
        index = 0
    }
    func pause() { timer?.invalidate(); running = false }
    func toggle() {
        if running { pause(); return }
        guard !cues.isEmpty else { return }
        if index >= cues.count { index = 0 }
        running = true; schedule()
    }
    func schedule() {
        timer?.invalidate()
        let duration = Double(cues[index].split(separator: " ").count) * 60 / speed
        timer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.index += 1
            if self.index >= self.cues.count { self.pause() } else { self.schedule() }
        }
    }
    func step(_ delta: Int) { pause(); index = min(max(0, index + delta), max(0, cues.count - 1)) }
}

enum CaptureError: LocalizedError {
    case missingDisplay, missingApplication, microphoneDenied
    var errorDescription: String? {
        switch self {
        case .missingDisplay: return "The selected display is unavailable."
        case .missingApplication: return "FloatPrompter could not verify its capture exclusion."
        case .microphoneDenied: return "Enable microphone access in System Settings, or turn off Microphone in the script editor."
        }
    }
}

final class Recorder: NSObject, ObservableObject, SCRecordingOutputDelegate, SCStreamDelegate {
    enum State { case idle, starting, recording, stopping }
    @Published var state = State.idle
    var stream: SCStream?
    var output: SCRecordingOutput?
    var destination: URL?
    var status: (String) -> Void = { _ in }
    @MainActor func begin(displayID: CGDirectDisplayID, microphone: Bool) async {
        guard state == .idle else { return }
        state = .starting
        do {
            if microphone {
                guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError.microphoneDenied }
            }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CaptureError.missingDisplay }
            guard let ownApp = content.applications.first(where: { $0.processID == ProcessInfo.processInfo.processIdentifier }) else { throw CaptureError.missingApplication }
            let filter = SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: [])
            let config = SCStreamConfiguration()
            let scale = min(CGFloat(filter.pointPixelScale), 3840 / filter.contentRect.width, 2160 / filter.contentRect.height)
            config.width = max(2, Int(filter.contentRect.width * scale) / 2 * 2)
            config.height = max(2, Int(filter.contentRect.height * scale) / 2 * 2)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.capturesAudio = true
            config.captureMicrophone = microphone
            config.excludesCurrentProcessAudio = true
            let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("FloatPrompter")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd HH-mm-ss"
            let url = folder.appendingPathComponent("Take " + stamp.string(from: Date()) + "-" + UUID().uuidString.prefix(4) + ".mp4")
            let file = SCRecordingOutputConfiguration()
            file.outputURL = url
            let writer = SCRecordingOutput(configuration: file, delegate: self)
            let capture = SCStream(filter: filter, configuration: config, delegate: self)
            try capture.addRecordingOutput(writer)
            stream = capture; output = writer; destination = url
            try await capture.startCapture()
        } catch { reset(); status(error.localizedDescription) }
    }
    @MainActor func stop() async {
        guard state == .recording, let stream else { return }
        state = .stopping
        do { try await stream.stopCapture() } catch { reset(); status(error.localizedDescription) }
    }
    func reset() { state = .idle; stream = nil; output = nil; destination = nil }
    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { if self.output === recordingOutput { self.state = .recording } }
    }
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async {
            guard self.output === recordingOutput else { return }
            let url = self.destination; self.reset()
            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { if self.output === recordingOutput { self.reset(); self.status(error.localizedDescription) } }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { if self.stream === stream { self.reset(); self.status(error.localizedDescription) } }
    }
}

struct Island: View {
    @ObservedObject var reader: Reader
    @ObservedObject var recorder: Recorder
    let expanded: Bool
    let resize: () -> Void
    let edit: () -> Void
    let record: () -> Void
    let coral = Color(red: 1, green: 0.48, blue: 0.32)
    func control(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 26, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: resize) {
                    HStack { Image(systemName: "waveform").foregroundColor(coral); Text(expanded ? "FLOATPROMPTER" : "FloatPrompter").font(.system(size: 11, weight: .semibold, design: .rounded)) }
                }.buttonStyle(.plain).help(expanded ? "Collapse island" : "Expand island")
                Spacer()
                if recorder.state != .idle { Circle().fill(Color.red).frame(width: 8, height: 8).accessibilityLabel("Recorder active") }
                control(expanded ? "chevron.up" : "chevron.down", expanded ? "Collapse" : "Expand", resize)
            }
            if expanded {
                Text(reader.cues.isEmpty ? "Add a script to begin." : reader.index == reader.cues.count ? "End of script" : reader.cues[reader.index])
                    .font(.system(size: 24, weight: .medium)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).minimumScaleFactor(0.5)
                HStack(spacing: 5) {
                    control("backward.end", "Previous cue") { reader.step(-1) }
                    control(reader.running ? "pause.fill" : "play.fill", reader.running ? "Pause" : "Play") { reader.toggle() }.foregroundColor(coral)
                    control("forward.end", "Next cue") { reader.step(1) }
                    Text("\(min(reader.index + 1, reader.cues.count))/\(reader.cues.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    control("square.and.pencil", "Edit script and reading speed", edit)
                    control(recorder.state == .recording ? "stop.circle.fill" : "record.circle", recorder.state == .recording ? "Stop and save recording" : "Record screen without island", record)
                        .foregroundColor(recorder.state == .recording ? .red : coral).disabled(recorder.state == .starting || recorder.state == .stopping)
                }
            }
        }.padding(.horizontal, expanded ? 23 : 15).padding(.vertical, expanded ? 12 : 2)
         .background(Color.black).clipShape(RoundedRectangle(cornerRadius: expanded ? 28 : 20)).foregroundStyle(.white).preferredColorScheme(.dark)
    }
}

struct Editor: View {
    @ObservedObject var reader: Reader
    @AppStorage("microphone") var mic = false
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your script").font(.largeTitle.bold())
            TextEditor(text: $reader.script).font(.system(size: 17)).padding(6).background(Color(nsColor: .textBackgroundColor)).cornerRadius(8)
            HStack { Text("Reading speed"); Slider(value: $reader.speed, in: 60...300, step: 5); Text("\(Int(reader.speed)) WPM").monospacedDigit() }
            Toggle("Include microphone in recordings", isOn: $mic)
            HStack { Text("Recordings save to Movies/FloatPrompter.").foregroundStyle(.secondary); Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction) }
        }.padding(22).frame(minWidth: 450, minHeight: 300)
    }
}

final class App: NSObject, NSApplicationDelegate {
    let reader = Reader(), recorder = Recorder()
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    var editor: NSWindow?
    var tray: NSStatusItem!
    var expanded = true
    var display: NSScreen { NSScreen.screens.first ?? NSScreen.main! }
    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.level = .statusBar; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.sharingType = .none
        recorder.status = { message in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(); alert.messageText = "Recording interrupted"; alert.informativeText = message; alert.runModal()
        }
        tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        tray.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "FloatPrompter")
        let menu = NSMenu()
        for (name, action) in [("Show island", #selector(show)), ("Edit script…", #selector(edit)), ("Quit FloatPrompter", #selector(quit))] {
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: ""); item.target = self
        }
        tray.menu = menu; show()
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { layout() }
    func layout() {
        let screen = display
        let width: CGFloat = expanded ? min(470, screen.frame.width - 24) : 160
        let height: CGFloat = expanded ? 158 : 32
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) - 2
        panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: top - height, width: width, height: height), display: true, animate: panel.isVisible)
    }
    @objc func show() {
        panel.contentView = NSHostingView(rootView: Island(reader: reader, recorder: recorder, expanded: expanded, resize: { self.expanded.toggle(); self.show() }, edit: edit, record: record))
        layout(); panel.orderFrontRegardless()
    }
    @objc func edit() {
        reader.pause()
        if editor == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 390), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "FloatPrompter"; window.sharingType = .none; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Editor(reader: reader) { window.orderOut(nil) })
            window.center(); editor = window
        }
        NSApp.activate(ignoringOtherApps: true); editor?.makeKeyAndOrderFront(nil)
    }
    func record() {
        guard let id = display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        Task { @MainActor in
            if recorder.state == .recording { await recorder.stop() }
            else { await recorder.begin(displayID: id.uint32Value, microphone: UserDefaults.standard.bool(forKey: "microphone")) }
        }
    }
    @objc func quit() {
        guard recorder.state == .idle else { NSSound.beep(); expanded = true; show(); return }
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
let menuBar = NSMenu()
let editItem = menuBar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
let editMenu = NSMenu(title: "Edit"); editItem.submenu = editMenu
for (title, action, key) in [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
    editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
}
app.mainMenu = menuBar
app.run()
