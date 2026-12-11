import AppKit
import SwiftUI
import AVFoundation
import CoreAudio
import AudioToolbox

struct Output {
    let id: AudioDeviceID
    let name: String
    let builtIn: Bool
}

func property<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0) == noErr
    }
}

func outputs() -> [Output] {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
    guard size > 0 else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard ids.withUnsafeMutableBufferPointer({
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, $0.baseAddress!)
    }) == noErr else { return [] }
    return ids.compactMap { id in
        var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0 else { return nil }
        var name: Unmanaged<CFString>?
        var transport: UInt32 = 0
        guard property(id, kAudioObjectPropertyName, &name), let name else { return nil }
        _ = property(id, kAudioDevicePropertyTransportType, &transport)
        return Output(id: id, name: name.takeRetainedValue() as String, builtIn: transport == kAudioDeviceTransportTypeBuiltIn)
    }.sorted { ($0.builtIn ? 0 : 1, $0.name) < ($1.builtIn ? 0 : 1, $1.name) }
}

// The device fader is independent of the app mixer and the system default output.
final class DeviceVolume {
    let device: AudioDeviceID
    private var originalVolume: Float32?
    private var originalMute: UInt32?

    init(device: AudioDeviceID) {
        self.device = device
        originalVolume = read(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, as: Float32.self)
        originalMute = read(kAudioDevicePropertyMute, as: UInt32.self)
    }

    private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private func read<T: ExpressibleByIntegerLiteral>(_ selector: AudioObjectPropertySelector, as type: T.Type) -> T? {
        var property = address(selector)
        guard AudioObjectHasProperty(device, &property) else { return nil }
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &property, 0, nil, &size, $0)
        }
        return result == noErr ? value : nil
    }

    @discardableResult
    private func write<T>(_ selector: AudioObjectPropertySelector, _ value: T) -> Bool {
        var property = address(selector)
        var value = value
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr
        }
    }

    func set(_ level: Float32) -> Bool {
        guard originalVolume != nil,
              write(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, level) else { return false }
        if originalMute == 1 { write(kAudioDevicePropertyMute, UInt32(0)) }
        return true
    }

    func restore() {
        if let originalMute { write(kAudioDevicePropertyMute, originalMute) }
        if let originalVolume { write(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, originalVolume) }
    }
}

enum WakeMusic: String, CaseIterable {
    case sunrise = "Sunrise Pop"
    case arcade = "Pocket Arcade"
    case mellow = "Morning Keys"
    case drive = "Early Drive"
    case bells = "Sunbeam Bells"

    var arrangement: (beat: Double, melody: [Int], bass: [Int], sparkle: Double, drums: Double, decay: Double) {
        switch self {
        case .sunrise:
            return (0.5, [64, 67, 72, 76, 62, 67, 71, 74, 64, 69, 72, 76, 65, 69, 72, 77], [48, 43, 45, 41], 0.06, 0.13, 3)
        case .arcade:
            return (0.24, [72, 79, 76, 84, 79, 76, 74, 71, 69, 76, 72, 81, 77, 72, 74, 79], [48, 43, 45, 41], 0.18, 0.09, 8)
        case .mellow:
            return (0.7, [67, 71, 74, 71, 66, 69, 74, 69, 64, 67, 71, 67, 60, 64, 69, 64], [43, 38, 40, 36], 0.025, 0, 4)
        case .drive:
            return (0.34, [57, 57, 64, 67, 60, 60, 67, 72, 55, 55, 62, 67, 53, 53, 60, 64], [45, 48, 43, 41], 0.08, 0.21, 2)
        case .bells:
            return (0.56, [79, 83, 86, 83, 76, 79, 83, 79, 74, 78, 81, 78, 71, 74, 79, 74], [43, 40, 38, 43], 0.12, 0, 9)
        }
    }
}

enum FinalAlarm: String, CaseIterable {
    case rooster = "Rooster"
    case chimes = "Bright Chimes"
    case digital = "Digital Pulse"
    case siren = "Rising Siren"
    case clock = "Twin-bell Clock"
}

final class Sound {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    init(device: AudioDeviceID) throws {
        guard let unit = engine.outputNode.audioUnit else { throw CocoaError(.featureUnsupported) }
        var selected = device
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &selected, UInt32(MemoryLayout.size(ofValue: selected)))
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        var size = UInt32(MemoryLayout.size(ofValue: selected))
        let read = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &selected, &size)
        guard read == noErr, selected == device else { throw CocoaError(.featureUnsupported) }
    }

    private func playLoop(seconds: Double, sample: (Double) -> Double) {
        player.stop()
        let rate = format.sampleRate
        let frames = AVAudioFrameCount((seconds * rate).rounded())
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for frame in 0..<Int(frames) {
            samples[frame] = Float(sample(Double(frame) / rate))
        }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
    }

    func playMusic(_ music: WakeMusic) {
        let arrangement = music.arrangement
        let melody = arrangement.melody.map { 440 * pow(2, Double($0 - 69) / 12) }
        let bass = arrangement.bass.map { 440 * pow(2, Double($0 - 69) / 12) }
        playLoop(seconds: arrangement.beat * Double(melody.count)) { time in
            let index = min(melody.count - 1, Int(time / arrangement.beat))
            let beat = time - Double(index) * arrangement.beat
            let envelope = max(0, min(1, beat * 100, (arrangement.beat - beat) * 100))
            let leadPhase = 2 * .pi * melody[index] * beat
            let bassPhase = 2 * .pi * bass[index / 4] * beat
            let kick = sin(2 * .pi * (75 * beat - 30 * beat * beat)) * exp(-beat * 30)
            return envelope * (0.20 * sin(leadPhase) * exp(-arrangement.decay * beat)
                + arrangement.sparkle * sin(2 * leadPhase) + 0.13 * sin(bassPhase) + arrangement.drums * kick)
        }
    }

    func playAlarm(_ alarm: FinalAlarm) throws {
        if alarm == .rooster {
            try playRecording("rooster", loop: true)
            return
        }
        playLoop(seconds: 2) { time in
            let pulse = time.truncatingRemainder(dividingBy: 0.5)
            func tone(_ hz: Double) -> Double { sin(2 * .pi * hz * pulse) }
            let onset = min(1, pulse * 180)
            let tail = min(1, (0.5 - pulse) * 180)
            switch alarm {
            case .chimes:
                let pitch = [784.0, 987.77, 1174.66, 1567.98][Int(time * 2)]
                return onset * tail * exp(-pulse * 8) * (0.52 * tone(pitch) + 0.22 * tone(pitch * 2.01))
            case .digital:
                guard pulse < 0.22 else { return 0 }
                return onset * min(1, (0.22 - pulse) * 180) * (0.5 * tone(880) + 0.21 * tone(1320))
            case .siren:
                let fade = min(1, time * 25, (2 - time) * 25)
                let phase = 2 * Double.pi * (430 * time + 160 * time * time)
                return fade * (0.56 * sin(phase) + 0.16 * sin(2 * phase))
            case .clock:
                let pitch = Int(time * 2).isMultiple(of: 2) ? 1050.0 : 1230.0
                return onset * tail * exp(-6 * pulse) * (0.5 * tone(pitch) + 0.20 * tone(pitch * 1.61) + 0.13 * tone(pitch * 2.42))
            case .rooster:
                return 0
            }
        }
    }

    func count(_ number: Int) throws {
        try playRecording(String(number))
    }

    func playRecording(_ name: String, loop: Bool = false) throws {
        player.stop()
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let file = try AVAudioFile(forReading: url)
        let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: source)
        guard source.format == format else { throw CocoaError(.fileReadCorruptFile) }
        player.scheduleBuffer(source, at: nil, options: loop ? .loops : [])
        player.play()
    }
}

final class AlarmApp: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 732, height: 502), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    @Published var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @Published var delay = "3"
    @Published var wakeMusic: WakeMusic = .sunrise {
        didSet { if !silentTest { preferences.set(wakeMusic.rawValue, forKey: "wakeMusic") } }
    }
    @Published var finalAlarm: FinalAlarm = .rooster {
        didSet { if !silentTest { preferences.set(finalAlarm.rawValue, forKey: "finalAlarm") } }
    }
    private let preferences = UserDefaults.standard
    private var menuBarItem: NSStatusItem?
    private let menuStatus = NSMenuItem(title: "Ready", action: nil, keyEquivalent: "")
    private var menuStop: NSMenuItem?
    @Published var selectedOutput: AudioDeviceID?
    @Published private(set) var status = "Ready"
    @Published private(set) var devices: [Output] = []
    var sound: Sound?
    var timer: Timer?
    var activity: NSObjectProtocol?
    var scheduled: Date?
    var countdown: Date?
    var volume: DeviceVolume?
    var musicStarted: Date?
    @Published private(set) var appliedVolume: Int?
    var ringing = false
    private(set) var playingAlarm: FinalAlarm = .rooster
    var spoken: Int?
    let silentTest = CommandLine.arguments.contains("--silent-test")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !silentTest { restoreSettings() }
        refresh()
        if silentTest {
            let arguments = CommandLine.arguments
            if let index = arguments.firstIndex(of: "--silent-test"), arguments.count > index + 2 {
                wakeMusic = WakeMusic(rawValue: arguments[index + 1]) ?? .sunrise
                finalAlarm = FinalAlarm(rawValue: arguments[index + 2]) ?? .rooster
            }
            test()
            return
        }
        window.title = "Wake up alarm"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        let hostingView = NSHostingView(rootView: AlarmView(alarm: self))
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 732, height: 502)), display: false)
        window.center()
        setupMenuBar()
        showWindow()
    }

    @objc func showWindow() {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menuStatus.isEnabled = false
        menu.addItem(menuStatus)
        menu.addItem(.separator())

        let show = NSMenuItem(title: "Open Wake up alarm", action: #selector(showWindow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)

        let stop = NSMenuItem(title: "Stop Alarm", action: #selector(self.stop), keyEquivalent: "")
        stop.target = self
        menu.addItem(stop)
        menuStop = stop

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Wake up alarm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        item.menu = menu
        menuBarItem = item
        updateMenuBar()
    }

    private func updateMenuBar() {
        guard let button = menuBarItem?.button else { return }
        let active = musicStarted != nil
        let armed = scheduled != nil
        let symbol = active ? "bell.and.waves.left.and.right.fill" : (armed ? "alarm.fill" : "alarm")
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Wake up alarm")
        button.toolTip = "Wake up alarm — \(status)"
        menuStatus.title = status
        menuStop?.title = armed ? "Disarm Alarm" : "Stop Alarm"
        menuStop?.isEnabled = armed || active
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    private func restoreSettings() {
        wakeMusic = preferences.string(forKey: "wakeMusic").flatMap(WakeMusic.init(rawValue:)) ?? .sunrise
        finalAlarm = preferences.string(forKey: "finalAlarm").flatMap(FinalAlarm.init(rawValue:)) ?? .rooster
        if let savedTime = preferences.object(forKey: "wakeTime") as? Date {
            let clock = Calendar.current.dateComponents([.hour, .minute], from: savedTime)
            if let hour = clock.hour, let minute = clock.minute {
                time = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? time
            }
        }
        if let minutes = preferences.object(forKey: "musicMinutes") as? Int, (1...60).contains(minutes) {
            delay = String(minutes)
        }
    }

    func refresh() {
        devices = outputs()
        if !devices.contains(where: { $0.id == selectedOutput }) {
            selectedOutput = devices.first(where: { $0.builtIn })?.id
        }
    }

    @objc func arm() {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.hour, .minute], from: time)
        guard let next = calendar.nextDate(after: Date(), matching: components, matchingPolicy: .nextTime) else { return }
        guard let minutes = Int(delay), (1...60).contains(minutes) else {
            show("Enter 1–60 minutes of music.")
            return
        }
        if start(at: next, musicSeconds: Double(minutes * 60)), !silentTest {
            preferences.set(time, forKey: "wakeTime")
            preferences.set(minutes, forKey: "musicMinutes")
        }
    }

    @objc func test() {
        guard scheduled == nil else { return }
        start(at: Date(), musicSeconds: 4)
    }

    @discardableResult
    func start(at date: Date, musicSeconds: TimeInterval) -> Bool {
        guard musicStarted == nil else { return false }
        guard let output = devices.first(where: { $0.id == selectedOutput }) else {
            show("Choose an audio output.")
            return false
        }
        // Verify that the selected output can be opened before arming.
        do { _ = try Sound(device: output.id) }
        catch { show("Could not open \(output.name). Refresh and try again."); return false }
        stop()
        scheduled = date
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Wake-up alarm is armed")
        show("Armed for \(date.formatted(date: .abbreviated, time: .shortened)) on \(output.name).")
        let music = wakeMusic
        let finalSound = finalAlarm
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick(output: output, musicSeconds: musicSeconds, music: music, finalSound: finalSound)
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick(output: output, musicSeconds: musicSeconds, music: music, finalSound: finalSound)
        return true
    }

    func tick(output: Output, musicSeconds: TimeInterval, music: WakeMusic, finalSound: FinalAlarm) {
        let now = Date()
        do {
            if let scheduled, now >= scheduled {
                sound = try Sound(device: output.id)
                if silentTest {
                    sound?.engine.mainMixerNode.outputVolume = 0
                } else {
                    volume = DeviceVolume(device: output.id)
                }
                musicStarted = now
                setVolume(10)
                sound?.playMusic(music)
                self.scheduled = nil
                countdown = now.addingTimeInterval(musicSeconds)
                show("\(music.rawValue) · \(output.name)")
                if !silentTest { showWindow() }
            } else if let countdown, now >= countdown {
                setVolume(100)
                let number = 10 - Int(now.timeIntervalSince(countdown))
                if number <= 0 {
                    self.countdown = nil
                    try sound?.playAlarm(finalSound)
                    playingAlarm = finalSound
                    ringing = true
                    show("\(finalSound.rawValue) alarm ringing. Press Stop.")
                } else if spoken != number {
                    spoken = number
                    try sound?.count(number)
                    show("Alarm in \(number)…")
                }
            } else if let musicStarted, !ringing {
                let progress = min(1, now.timeIntervalSince(musicStarted) / musicSeconds)
                setVolume(10 + Int(90 * progress))
            }
        } catch {
            stop()
            show("Audio failed on \(output.name). Refresh and try again.")
            if !silentTest { showWindow() }
        }
    }

    func setVolume(_ percent: Int) {
        guard appliedVolume != percent else { return }
        appliedVolume = percent
        let level = Float32(percent) / 100
        if !silentTest {
            sound?.player.volume = volume?.set(level) == true ? 1 : level
        } else if percent == 10 || percent == 100 {
            show("Volume \(percent)%")
        }
    }

    @objc func stop() {
        timer?.invalidate()
        timer = nil
        sound?.player.stop()
        sound?.engine.stop()
        sound = nil
        scheduled = nil
        countdown = nil
        spoken = nil
        volume?.restore()
        volume = nil
        musicStarted = nil
        appliedVolume = nil
        ringing = false
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        show("Ready")
    }

    func show(_ message: String) {
        status = message
        updateMenuBar()
        if silentTest { FileHandle.standardOutput.write(Data((message + "\n").utf8)) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { musicStarted == nil }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        musicStarted == nil ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct AlarmView: View {
    @ObservedObject var alarm: AlarmApp
    @Environment(\.colorScheme) private var colorScheme

    private let turquoise = Color(red: 0.04, green: 0.57, blue: 0.55)
    private let coral = Color(red: 0.98, green: 0.29, blue: 0.30)
    private static let rooster = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        HStack(spacing: 0) {
            artwork
                .frame(width: 252)

            VStack(alignment: .leading, spacing: 18) {
                Text("Wake up alarm")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)

                if alarm.musicStarted == nil {
                    settings
                } else {
                    activeDisplay
                }

                statusCard

                actions
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background {
                LinearGradient(
                    colors: [coral.opacity(colorScheme == .dark ? 0.15 : 0.09),
                             turquoise.opacity(colorScheme == .dark ? 0.18 : 0.10)],
                    startPoint: .topTrailing, endPoint: .bottomLeading
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    private var artwork: some View {
        ZStack {
            LinearGradient(
                colors: [coral, Color(red: 1, green: 0.59, blue: 0.30), Color(red: 1, green: 0.79, blue: 0.43)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )

            RadialGradient(colors: [.yellow.opacity(0.55), .clear],
                           center: .center, startRadius: 12, endRadius: 150)
                .accessibilityHidden(true)

            VStack(spacing: 24) {
                if let image = Self.rooster {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 184, height: 184)
                        .rotationEffect(.degrees(-7))
                        .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 12)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 9) {
                    phase("Music", icon: "music.note", active: alarm.musicStarted != nil && alarm.spoken == nil && !alarm.ringing)
                    phase("Count", icon: "timer", active: alarm.spoken != nil && !alarm.ringing)
                    phase("Alarm", icon: "bell.fill", active: alarm.ringing)
                }
                .foregroundStyle(Color(red: 0.22, green: 0.09, blue: 0.08))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white.opacity(0.24), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Alarm sequence: music, countdown, alarm")
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func phase(_ title: String, icon: String, active: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
            Text(title)
                .font(.caption2.weight(.semibold))
        }
        .frame(width: 54, height: 42)
        .background(.white.opacity(active ? 0.72 : 0), in: RoundedRectangle(cornerRadius: 11))
    }

    private var activeDisplay: some View {
        VStack(spacing: 8) {
            if alarm.ringing {
                Image(systemName: "bell.and.waves.left.and.right.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(coral)
                    .accessibilityHidden(true)
                Text(alarm.playingAlarm.rawValue)
                    .font(.title2.bold())
            } else if let seconds = alarm.spoken {
                Text(seconds, format: .number)
                    .font(.system(size: 60, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel("\(seconds) seconds until the alarm")
                Text("Countdown")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(turquoise)
                    .accessibilityHidden(true)
                Text("Wake-up music")
                    .font(.title2.bold())
            }
        }
        .frame(maxWidth: .infinity, minHeight: 130)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(alarm.ringing ? coral : turquoise)
                .frame(width: 34, height: 34)
                .background((alarm.ringing ? coral : turquoise).opacity(0.14), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                if let scheduled = alarm.scheduled, alarm.musicStarted == nil {
                    Text(scheduled, style: .relative)
                        .accessibilityLabel("Time until alarm")
                        .font(.callout.weight(.semibold))
                    Text(alarm.status).font(.caption).foregroundStyle(.secondary)
                } else {
                    if alarm.ringing {
                        Text("Press Stop or Escape.").font(.callout.weight(.semibold))
                    } else if alarm.spoken != nil {
                        Text("Spoken countdown in progress").font(.callout.weight(.semibold))
                    } else {
                        Text(alarm.status).font(.callout.weight(.semibold))
                    }
                    if let volume = alarm.appliedVolume, alarm.spoken == nil, !alarm.ringing {
                        ProgressView(value: Double(volume), total: 100) {
                            Text("Volume \(volume)%").font(.caption).foregroundStyle(.secondary)
                        }
                        .tint(turquoise)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var settings: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                settingTile("Wake time", icon: "alarm") {
                    DatePicker("Wake time", selection: $alarm.time, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .controlSize(.large)
                }

                settingTile("Music duration", icon: "hourglass") {
                    HStack(spacing: 7) {
                        TextField("Minutes of music", text: $alarm.delay)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 32)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        Text("min").font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Stepper("Music duration", onIncrement: { adjustDuration(by: 1) },
                                onDecrement: { adjustDuration(by: -1) })
                            .labelsHidden()
                    }
                }
            }

            VStack(spacing: 0) {
                audioRow("Wake-up music", icon: "music.note") {
                    selectionMenu("Wake-up music", value: alarm.wakeMusic.rawValue) {
                        Picker("Wake-up music", selection: $alarm.wakeMusic) {
                            ForEach(WakeMusic.allCases, id: \.self) { music in
                                Text(music.rawValue).tag(music)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }

                Divider().padding(.leading, 36)

                audioRow("Alarm sound", icon: "bell") {
                    selectionMenu("Alarm sound", value: alarm.finalAlarm.rawValue) {
                        Picker("Alarm sound", selection: $alarm.finalAlarm) {
                            ForEach(FinalAlarm.allCases, id: \.self) { sound in
                                Text(sound.rawValue).tag(sound)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }

                Divider().padding(.leading, 36)

                audioRow("Audio output", icon: "speaker.wave.2") {
                    selectionMenu("Audio output", value: selectedOutputName) {
                        Picker("Audio output", selection: $alarm.selectedOutput) {
                            if alarm.selectedOutput == nil {
                                Text("Choose an output").tag(nil as AudioDeviceID?)
                            }
                            ForEach(alarm.devices, id: \.id) { output in
                                Text(output.name).tag(Optional(output.id))
                            }
                        }
                        .pickerStyle(.inline)
                        Divider()
                        Button("Refresh Audio Outputs", action: alarm.refresh)
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.07))
                    .allowsHitTesting(false)
            }
        }
    }

    private var selectedOutputName: String {
        alarm.devices.first { $0.id == alarm.selectedOutput }?.name ?? "Choose an output"
    }

    private func settingTile<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
                .frame(height: 30)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.07))
                .allowsHitTesting(false)
        }
    }

    private func audioRow<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(colorScheme == .dark ? Color.mint : turquoise)
                .frame(width: 27, height: 27)
                .background(turquoise.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text(title)
                .font(.callout.weight(.medium))
                .fixedSize()
            Spacer(minLength: 10)
            content()
                .frame(width: 204)
        }
        .frame(height: 43)
    }

    private func selectionMenu<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: 8) {
                Text(value)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func adjustDuration(by change: Int) {
        let current = min(60, max(1, Int(alarm.delay) ?? 3))
        alarm.delay = String(min(60, max(1, current + change)))
    }

    private var statusSymbol: String {
        if alarm.ringing { return "bell.and.waves.left.and.right.fill" }
        if alarm.spoken != nil { return "timer" }
        if alarm.musicStarted != nil { return "waveform" }
        if alarm.scheduled != nil { return "alarm.fill" }
        return "bell"
    }

    @ViewBuilder private var actions: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    armButton.buttonStyle(.glassProminent)
                    testButton.buttonStyle(.glass)
                    if alarm.musicStarted != nil {
                        stopButton.buttonStyle(.glassProminent)
                    } else {
                        stopButton.buttonStyle(.glass)
                    }
                }
            }
            .controlSize(.large)
        } else {
            HStack(spacing: 10) {
                armButton.buttonStyle(.borderedProminent)
                testButton.buttonStyle(.bordered)
                stopButton.buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
    }

    private var armButton: some View {
        Button(action: alarm.arm) {
            Label(alarm.scheduled == nil ? "Arm Alarm" : "Re-arm", systemImage: "alarm")
        }
        .tint(turquoise)
        .disabled(alarm.musicStarted != nil)
    }

    private var testButton: some View {
        Button(action: alarm.test) {
            Label("Test", systemImage: "play.fill")
        }
        .disabled(alarm.scheduled != nil || alarm.musicStarted != nil)
        .help(alarm.scheduled == nil ? "Run the full alarm in test mode" : "Disarm the scheduled alarm before testing")
    }

    @ViewBuilder private var stopButton: some View {
        if alarm.musicStarted != nil {
            stopAction.keyboardShortcut(.cancelAction)
        } else {
            stopAction.disabled(alarm.scheduled == nil)
        }
    }

    private var stopAction: some View {
        Button(role: .destructive, action: alarm.stop) {
            Label(alarm.scheduled == nil ? "Stop" : "Disarm", systemImage: "stop.fill")
        }
        .tint(coral)
    }
}

let app = NSApplication.shared
let delegate = AlarmApp()
app.delegate = delegate
app.setActivationPolicy(delegate.silentTest ? .prohibited : .regular)
app.run()
