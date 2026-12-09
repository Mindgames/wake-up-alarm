import AppKit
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

    func playMusic() {
        player.stop()
        let seconds = 8.0
        let rate = format.sampleRate
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        let melody = [64, 67, 72, 76, 62, 67, 71, 74, 64, 69, 72, 76, 65, 69, 72, 77]
        let bass = [48, 43, 45, 41]
        for frame in 0..<Int(frames) {
            let time = Double(frame) / rate
            let beat = time.truncatingRemainder(dividingBy: 0.5)
            let envelope = max(0, min(1, beat * 100, (0.5 - beat) * 100))
            func tone(_ note: Int) -> Double {
                sin(2 * .pi * 440 * pow(2, Double(note - 69) / 12) * time)
            }
            let lead = melody[min(Int(time * 2), 15)]
            let root = bass[min(Int(time / 2), 3)]
            let kick = sin(2 * .pi * (75 * beat - 30 * beat * beat)) * exp(-beat * 30)
            samples[frame] = Float(envelope * (0.20 * tone(lead) * exp(-3 * beat) + 0.06 * tone(lead + 12) + 0.13 * tone(root) + 0.13 * kick))
        }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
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

final class AlarmApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 320), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    let time = NSDatePicker()
    let delay = NSTextField(string: "3")
    let device = NSPopUpButton()
    let status = NSTextField(labelWithString: "Ready")
    var devices: [Output] = []
    var sound: Sound?
    var timer: Timer?
    var activity: NSObjectProtocol?
    var scheduled: Date?
    var countdown: Date?
    var volume: DeviceVolume?
    var musicStarted: Date?
    var appliedVolume: Int?
    var ringing = false
    var spoken: Int?
    let silentTest = CommandLine.arguments.contains("--silent-test")

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Wake up alarm"
        window.delegate = self
        window.center()
        time.datePickerElements = [.hourMinute]
        time.dateValue = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
        delay.alignment = .right
        delay.widthAnchor.constraint(equalToConstant: 65).isActive = true
        refresh()
        status.maximumNumberOfLines = 3
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let title = NSTextField(labelWithString: "Wake up alarm")
        title.font = .systemFont(ofSize: 33, weight: .bold)
        let buttons = NSStackView(views: [
            NSButton(title: "Arm Alarm", target: self, action: #selector(arm)),
            NSButton(title: "Test", target: self, action: #selector(test)),
            NSButton(title: "Stop", target: self, action: #selector(stop))
        ])
        buttons.spacing = 12
        let stack = NSStackView(views: [
            title, row("Wake time", time), row("Minutes of music", delay),
            row("Audio output", device, NSButton(title: "Refresh", target: self, action: #selector(refresh))),
            buttons, status
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 15
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -26),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 23),
            status.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor)
        ])
        if silentTest {
            test()
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func row(_ label: String, _ controls: NSView...) -> NSStackView {
        let field = NSTextField(labelWithString: label)
        field.widthAnchor.constraint(equalToConstant: 122).isActive = true
        field.font = .systemFont(ofSize: 13, weight: .medium)
        let row = NSStackView(views: [field] + controls)
        row.spacing = 8
        return row
    }

    @objc func refresh() {
        let previous = devices.indices.contains(device.indexOfSelectedItem) ? devices[device.indexOfSelectedItem].id : nil
        devices = outputs()
        device.removeAllItems()
        for output in devices {
            let item = NSMenuItem(title: output.name, action: nil, keyEquivalent: "")
            device.menu?.addItem(item)
        }
        device.selectItem(at: devices.firstIndex { $0.id == previous } ?? devices.firstIndex { $0.builtIn } ?? -1)
    }

    @objc func arm() {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.hour, .minute], from: time.dateValue)
        guard let next = calendar.nextDate(after: Date(), matching: components, matchingPolicy: .nextTime) else { return }
        guard let minutes = Int(delay.stringValue), (1...60).contains(minutes) else {
            show("Enter 1–60 minutes of music.")
            return
        }
        start(at: next, musicSeconds: Double(minutes * 60))
    }

    @objc func test() { start(at: Date(), musicSeconds: 4) }

    func start(at date: Date, musicSeconds: TimeInterval) {
        guard musicStarted == nil else { return }
        guard devices.indices.contains(device.indexOfSelectedItem) else {
            show("Choose an audio output.")
            return
        }
        let output = devices[device.indexOfSelectedItem]
        // Verify that the selected output can be opened before arming.
        do { _ = try Sound(device: output.id) }
        catch { show("Could not open \(output.name). Refresh and try again."); return }
        stop()
        scheduled = date
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Wake-up alarm is armed")
        show("Armed for \(date.formatted(date: .abbreviated, time: .shortened)) on \(output.name).")
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick(output: output, musicSeconds: musicSeconds)
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick(output: output, musicSeconds: musicSeconds)
    }

    func tick(output: Output, musicSeconds: TimeInterval) {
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
                sound?.playMusic()
                self.scheduled = nil
                countdown = now.addingTimeInterval(musicSeconds)
                show("Playing music on \(output.name).")
            } else if let countdown, now >= countdown {
                setVolume(100)
                let number = 10 - Int(now.timeIntervalSince(countdown))
                if number <= 0 {
                    self.countdown = nil
                    try sound?.playRecording("rooster", loop: true)
                    ringing = true
                    show("Rooster alarm ringing. Press Stop.")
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
        status.stringValue = message
        if silentTest { FileHandle.standardOutput.write(Data((message + "\n").utf8)) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { musicStarted == nil }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        musicStarted == nil ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = AlarmApp()
app.delegate = delegate
app.setActivationPolicy(delegate.silentTest ? .prohibited : .regular)
app.run()
