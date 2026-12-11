// Cyrus Remote — macOS controller for Cyrus ONE / ONE HD amplifiers over Bluetooth LE.
// Protocol (from github.com/vitkuv/cyrus-one-hass, verified against a ONE HD):
//   service bc2f4cc6-aaef-4351-9034-d66268e328f0, characteristic 06d1e5e7-79ad-4a71-8faa-373789f7d93c
//   frame: 0x40 0x2B <cmd> <'0'+len> <ASCII payload> 0x25   (same framing for notifications)
import SwiftUI
import CoreBluetooth
import AppKit

let serviceUUID = CBUUID(string: "bc2f4cc6-aaef-4351-9034-d66268e328f0")
let dataCharUUID = CBUUID(string: "06d1e5e7-79ad-4a71-8faa-373789f7d93c")

enum Cmd: UInt8 {
    case fetch = 0x46, mute = 0x4D, volume = 0x56, source = 0x49, balance = 0x58
    case avDirect = 0x41, brightness = 0x42, dac = 0x44, headphone = 0x48
    case version = 0x54, serial = 0x53
}

let sourcesONE = ["Bluetooth", "Phono", "AUX 3", "AUX 4", "AUX 5", "AV"]
let sourcesONEHD = ["Bluetooth", "USB", "Optical", "SPDIF", "Phono", "AUX 6", "AUX 7", "AV"]
let maxVolume = 90.0

final class Amp: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var status = "Starting…"
    @Published var connected = false
    @Published var deviceName = ""
    @Published var isHD = true
    @Published var volume: Double = 0      // amp units 0…90
    @Published var muted = false
    @Published var source = 0              // 1-based input index
    @Published var balance: Double = 0     // -10 (L) … +10 (R)
    @Published var avDirect = false
    @Published var headphones = false
    @Published var firmware = ""
    @Published var serial = ""
    @Published var confirmAV = false

    var sources: [String] { isHD ? sourcesONEHD : sourcesONE }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var dataChar: CBCharacteristic?
    private var queue: [(cmd: UInt8, payload: Data)] = []
    private var sending = false
    private var lastLocal: [UInt8: Date] = [:]   // suppress echo while the user is dragging
    private var connectTimer: Timer?
    private var searchTimer: Timer?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
        // After sleep the link may be dead or held by macOS without us; re-check on wake/unlock.
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.verifyLink() }
        }
        nc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.verifyLink()
        }
    }

    /// If we think we're connected but the peripheral isn't, reconnect; if connected, refresh state.
    private func verifyLink() {
        guard central.state == .poweredOn else { return }
        if connected, let p = peripheral, p.state == .connected {
            for c: Cmd in [.mute, .source, .volume, .balance, .avDirect, .headphone] { fetch(c) }
        } else if !connected && peripheral == nil {
            findAmp()
        } else {
            reconnect()
        }
    }

    // MARK: Public controls

    func setVolume(_ v: Double) {
        let v = min(max(v.rounded(), 0), maxVolume)
        volume = v
        mark(.volume)
        send(.volume, String(format: "%02d", Int(v)))
    }
    func stepVolume(_ d: Double) { setVolume(volume + d) }

    func toggleMute() {
        muted.toggle()
        send(.mute, muted ? "1" : "0")
    }

    func setSource(_ index1: Int) {
        source = index1
        mark(.source)
        send(.source, String(index1))
    }

    func setBalance(_ b: Double) {
        let b = min(max(b.rounded(), -10), 10)
        balance = b
        mark(.balance)
        send(.balance, String(format: "%02d", Int(b) + 10))
    }

    func setAVDirect(_ on: Bool) {
        avDirect = on
        mark(.avDirect)
        send(.avDirect, on ? "1" : "0")
    }

    func brightness(up: Bool) { send(.brightness, up ? "+" : "-") }

    func reconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        resetLink()
        findAmp()
    }

    // MARK: Framing / queue

    private func mark(_ c: Cmd) { lastLocal[c.rawValue] = Date() }

    private func send(_ cmd: Cmd, _ payload: String) {
        send(cmd.rawValue, Data(payload.utf8))
    }

    private func send(_ cmd: UInt8, _ payload: Data) {
        guard connected else { return }
        // Coalesce: keep only the newest pending value for the same setter (e.g. slider drags).
        if cmd != Cmd.fetch.rawValue, let i = queue.firstIndex(where: { $0.cmd == cmd }) {
            queue[i].payload = payload
        } else {
            queue.append((cmd, payload))
        }
        pump()
    }

    private func fetch(_ c: Cmd) { send(Cmd.fetch.rawValue, Data([c.rawValue])) }

    private func pump() {
        guard !sending, !queue.isEmpty, let p = peripheral, let ch = dataChar else { return }
        let item = queue.removeFirst()
        var frame = Data([0x40, 0x2B, item.cmd, 0x30 + UInt8(item.payload.count)])
        frame.append(item.payload)
        frame.append(0x25)
        sending = true
        p.writeValue(frame, for: ch, type: .withResponse)
        // The amp wants ~200 ms between commands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.sending = false
            self?.pump()
        }
    }

    private func handle(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 5, b.first == 0x40, b.last == 0x25 else { return }
        let cmd = b[2]
        let s = String(decoding: b[4..<(b.count - 1)], as: UTF8.self)
        // Ignore echoes of something the user changed in the last ~0.7 s to avoid slider jumps.
        if let t = lastLocal[cmd], Date().timeIntervalSince(t) < 0.7 { return }
        switch Cmd(rawValue: cmd) {
        case .dac: isHD = (s == "1")
        case .mute:
            muted = (s == "1")
            fetch(.headphone)
        case .avDirect: avDirect = (s == "1")
        case .headphone: headphones = (s == "1")
        case .volume: if let v = Double(s) { volume = v }
        case .balance: if let v = Double(s) { balance = v - 10 }
        case .source: if let v = Int(s) { source = v }
        case .version: firmware = s.map(String.init).joined(separator: ".")
        case .serial: serial = s
        default: break
        }
    }

    // MARK: CoreBluetooth

    private func resetLink() {
        connectTimer?.invalidate()
        searchTimer?.invalidate()
        connected = false
        dataChar = nil
        peripheral = nil
        queue.removeAll()
        sending = false
    }

    /// A connected BLE device stops advertising. macOS can keep the amp connected at the system
    /// level (e.g. across sleep) after our app lost it, so check for that before/while scanning.
    private func systemConnectedAmp() -> CBPeripheral? {
        central.retrieveConnectedPeripherals(withServices: [serviceUUID]).first
    }

    private func findAmp() {
        guard central.state == .poweredOn, peripheral == nil else { return }
        if let p = systemConnectedAmp() {
            attach(p, name: p.name ?? "Cyrus amp")
            return
        }
        status = "Searching for amplifier…"
        central.scanForPeripherals(withServices: nil, options: nil)
        searchTimer?.invalidate()
        searchTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.peripheral == nil, let p = self.systemConnectedAmp() else { return }
            self.central.stopScan()
            self.attach(p, name: p.name ?? "Cyrus amp")
        }
    }

    private func startScan() { findAmp() }

    private func attach(_ p: CBPeripheral, name: String) {
        searchTimer?.invalidate()
        peripheral = p
        deviceName = name
        status = "Connecting to \(name)…"
        p.delegate = self
        central.connect(p, options: nil)
        // The amp first advertises a temporary address; if that one goes away, start over.
        connectTimer?.invalidate()
        connectTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self, !self.connected else { return }
            self.reconnect()
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: startScan()
        case .unauthorized: status = "Bluetooth access denied — allow it in System Settings › Privacy & Security › Bluetooth"
        case .poweredOff: status = "Bluetooth is off"; resetLink()
        default: status = "Bluetooth unavailable"
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        guard name.hasPrefix("ONE-"), peripheral == nil else { return }
        c.stopScan()
        attach(p, name: name)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        status = "Discovering services…"
        p.discoverServices([serviceUUID])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        resetLink()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.startScan() }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        resetLink()
        status = "Disconnected — searching…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.startScan() }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svc = p.services?.first(where: { $0.uuid == serviceUUID }) else {
            status = "Not a Cyrus control service"; return
        }
        p.discoverCharacteristics([dataCharUUID], for: svc)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor svc: CBService, error: Error?) {
        guard let ch = svc.characteristics?.first(where: { $0.uuid == dataCharUUID }) else { return }
        dataChar = ch
        p.setNotifyValue(true, for: ch)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == dataCharUUID, ch.isNotifying else { return }
        connectTimer?.invalidate()
        connected = true
        status = "Connected"
        for c: Cmd in [.dac, .avDirect, .balance, .headphone, .mute, .serial, .source, .version, .volume] {
            fetch(c)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        if let d = ch.value { handle(d) }
    }

    // Writes return "Unlikely error" on this firmware even though they succeed; ignore.
    func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {}
}

// MARK: - UI

struct ControlsView: View {
    @ObservedObject var amp: Amp
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 18) {
            header
            volumeSection
            sourceSection
            if !compact {
                balanceSection
                extrasSection
                footer
            }
        }
        .padding(compact ? 14 : 22)
        .disabled(!amp.connected)
        .confirmationDialog("Turn on AV Direct?", isPresented: $amp.confirmAV) {
            Button("Turn On AV Direct", role: .destructive) { amp.setAVDirect(true) }
        } message: {
            Text("AV Direct sets the AV input to fixed full gain for use with a processor. Only enable it if a volume-controlled device is connected to AV.")
        }
    }

    var header: some View {
        HStack {
            Circle().fill(amp.connected ? .green : .orange).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(amp.connected ? (amp.isHD ? "Cyrus ONE HD" : "Cyrus ONE") : "Cyrus Remote")
                    .font(.headline)
                Text(amp.connected ? amp.deviceName : amp.status)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button { amp.reconnect() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Reconnect").disabled(false)
        }
    }

    var volumeSection: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(amp.volume))")
                    .font(.system(size: compact ? 34 : 52, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(amp.muted ? .secondary : .primary)
                Text("/ 90").foregroundStyle(.secondary)
                Spacer()
                Button { amp.toggleMute() } label: {
                    Label(amp.muted ? "Muted" : "Mute",
                          systemImage: amp.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .tint(amp.muted ? .red : nil)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("m", modifiers: [])
            }
            HStack {
                Button { amp.stepVolume(-1) } label: { Image(systemName: "minus") }
                    .keyboardShortcut(.downArrow, modifiers: [])
                Slider(value: Binding(get: { amp.volume }, set: { amp.setVolume($0) }),
                       in: 0...maxVolume, step: 1)
                Button { amp.stepVolume(1) } label: { Image(systemName: "plus") }
                    .keyboardShortcut(.upArrow, modifiers: [])
            }
        }
    }

    var sourceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Input").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array(amp.sources.enumerated()), id: \.offset) { i, name in
                    let selected = amp.source == i + 1
                    Button { amp.setSource(i + 1) } label: {
                        Text(name).font(.callout).frame(maxWidth: .infinity, minHeight: 26)
                    }
                    .buttonStyle(.bordered)
                    .tint(selected ? .accentColor : nil)
                    .background(selected ? Color.accentColor.opacity(0.25) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [])
                }
            }
        }
    }

    var balanceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Balance").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(amp.balance == 0 ? "Centre" :
                        amp.balance < 0 ? "L \(Int(-amp.balance))" : "R \(Int(amp.balance))")
                    .font(.caption).monospacedDigit()
                Button("Reset") { amp.setBalance(0) }
                    .buttonStyle(.borderless).font(.caption)
                    .disabled(amp.balance == 0)
            }
            HStack {
                Text("L").font(.caption)
                Slider(value: Binding(get: { amp.balance }, set: { amp.setBalance($0) }),
                       in: -10...10, step: 1)
                Text("R").font(.caption)
            }
        }
    }

    var extrasSection: some View {
        HStack {
            Toggle("AV Direct", isOn: Binding(
                get: { amp.avDirect },
                set: { on in if on { amp.confirmAV = true } else { amp.setAVDirect(false) } }))
            .toggleStyle(.switch)
            Spacer()
            Text("Display").font(.caption).foregroundStyle(.secondary)
            Button { amp.brightness(up: false) } label: { Image(systemName: "sun.min") }
                .help("Dimmer")
            Button { amp.brightness(up: true) } label: { Image(systemName: "sun.max.fill") }
                .help("Brighter")
        }
    }

    var footer: some View {
        HStack(spacing: 14) {
            if amp.headphones { Label("Headphones", systemImage: "headphones") }
            Spacer()
            if !amp.firmware.isEmpty { Text("FW \(amp.firmware)") }
            if !amp.serial.isEmpty { Text("S/N \(amp.serial)") }
        }
        .font(.caption2).foregroundStyle(.secondary)
    }
}

@main
struct CyrusRemoteApp: App {
    @StateObject private var amp = Amp()

    var body: some Scene {
        Window("Cyrus Remote", id: "main") {
            ControlsView(amp: amp).frame(width: 440)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            ControlsView(amp: amp, compact: true).frame(width: 340)
        } label: {
            Image(systemName: amp.connected ? (amp.muted ? "hifispeaker" : "hifispeaker.fill") : "hifispeaker")
        }
        .menuBarExtraStyle(.window)
    }
}
