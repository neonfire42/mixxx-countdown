import CoreMIDI
import Foundation
import Network
#if BRIDGE_APP
import AppKit

final class BridgeMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let status = NSMenuItem(title: "Starting bridge…", action: nil, keyEquivalent: "")
    private let first = NSMenuItem(title: "Deck 1  —", action: nil, keyEquivalent: "")
    private let second = NSMenuItem(title: "Deck 2  —", action: nil, keyEquivalent: "")
    private let address = NSMenuItem(title: "Wi-Fi address unavailable", action: nil, keyEquivalent: "")
    private var url: String?

    init(bridge: Bridge) {
        super.init()
        item.button?.title = "Mixxx"
        let menu = NSMenu()
        for entry in [status, first, second, .separator(), address] { menu.addItem(entry) }
        let copy = NSMenuItem(title: "Copy bridge URL", action: #selector(copyURL), keyEquivalent: "c")
        copy.target = self
        menu.addItem(copy)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Mixxx Bridge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        update(bridge)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update(bridge) }
    }

    private func update(_ bridge: Bridge) {
        let snapshot = bridge.queue.sync { bridge.snapshot(demo: false) }
        status.title = snapshot.live ? "Connected to Mixxx" : "Waiting for Mixxx MIDI"
        for (index, row) in [first, second].enumerated() {
            guard snapshot.decks.indices.contains(index) else {
                row.title = "Deck \(index + 1)  —"
                continue
            }
            let deck = snapshot.decks[index]
            let reading = deck.remaining.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? deck.state.capitalized
            let percent = deck.remainingPercent.map { " · \($0)% left" } ?? ""
            row.title = "Deck \(index + 1)  \(reading)\(percent)"
        }
        url = Self.wifiAddress().map { "http://\($0):8765/decks" }
        address.title = url ?? "Wi-Fi address unavailable"
    }

    @objc private func copyURL() {
        guard let url else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    private static func wifiAddress() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return nil }
        defer { freeifaddrs(addresses) }
        var entry = addresses
        var fallback: String?
        while let current = entry {
            let info = current.pointee
            entry = info.ifa_next
            let name = String(cString: info.ifa_name)
            guard name.hasPrefix("en"), let addr = info.ifa_addr, Int32(addr.pointee.sa_family) == AF_INET else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if name == "en0" { return ip }
                fallback = fallback ?? ip
            }
        }
        return fallback
    }
}
#endif

struct Deck: Codable {
    let state: String
    let remaining: Int?
    var remainingPercent: Int? = nil
    var endOfTrack: Bool? = nil
}

func decodeDeck(flags: UInt8, seconds: Int) -> Deck {
    if flags & 1 == 0 { return Deck(state: "empty", remaining: nil) }
    if flags & 2 == 0 { return Deck(state: "paused", remaining: nil) }
    if flags & 4 != 0 { return Deck(state: "looping", remaining: nil) }
    if flags & 8 != 0 { return Deck(state: "reverse", remaining: nil) }
    return Deck(state: "playing", remaining: seconds)
}

func decode(_ bytes: [UInt8]) -> [Deck]? {
    guard bytes.count == 12, bytes.prefix(5).elementsEqual([0xF0, 0x7D, 0x50, 0x43, 1]),
          bytes.last == 0xF7, bytes[5..<11].allSatisfy({ $0 < 128 }) else { return nil }
    return [5, 8].map { offset in
        decodeDeck(flags: bytes[offset], seconds: Int(bytes[offset + 1]) + Int(bytes[offset + 2]) * 128)
    }
}

struct Snapshot: Codable {
    let live: Bool
    let decks: [Deck]
}

final class Bridge {
    let queue = DispatchQueue(label: "mixxx-countdown")
    let started = ProcessInfo.processInfo.systemUptime
    var latest: (decks: [Deck], timestamp: TimeInterval)?
    var midiMessage: [UInt8] = []
    var traceHTTP = false

    var shortMessage: [UInt8] = []
    var deckSeconds = [0, 0]
    var deckPercent: [Int?] = [nil, nil]
    var deckWarning: [Bool?] = [nil, nil]
    var firstDeck: Deck?
    var bytesReceived = 0
    var framesReceived = 0

    private func record(_ decks: [Deck]) {
        framesReceived += 1
        latest = (decks, ProcessInfo.processInfo.systemUptime)
    }

    private func receiveShortByte(_ byte: UInt8) {
        if byte >= 0x80 {
            shortMessage = [0xE0, 0xE1, 0xB0, 0xB1].contains(byte) ? [byte] : []
            return
        }
        guard !shortMessage.isEmpty else { return }
        shortMessage.append(byte)
        guard shortMessage.count == 3 else { return }
        let status = shortMessage[0]
        let deck = Int(status & 1)
        let first = shortMessage[1]
        let second = shortMessage[2]
        // Retain the status byte for MIDI running status.
        shortMessage = [status]
        if status & 0xF0 == 0xE0 {
            deckSeconds[deck] = Int(first) + Int(second) * 128
        } else if first == 111 && second <= 100 {
            deckPercent[deck] = Int(second)
        } else if first == 112 && second <= 1 {
            deckWarning[deck] = second == 1
        } else if first == 110 && second < 16 {
            var state = decodeDeck(flags: second, seconds: deckSeconds[deck])
            if state.state == "playing" { state.remainingPercent = deckPercent[deck] }
            if state.state == "playing" { state.endOfTrack = deckWarning[deck] }
            deckPercent[deck] = nil
            deckWarning[deck] = nil
            if deck == 0 { firstDeck = state }
            else if let firstDeck {
                record([firstDeck, state])
                self.firstDeck = nil
            }
        }
    }

    func receiveMIDI(_ bytes: [UInt8]) {
        bytesReceived += bytes.count
        for byte in bytes where byte < 0xF8 {
            if byte == 0xF0 {
                shortMessage.removeAll(keepingCapacity: true)
                midiMessage = [byte]
            } else if !midiMessage.isEmpty && byte <= 0xF7 {
                midiMessage.append(byte)
                if byte == 0xF7 || midiMessage.count >= 12 {
                    if let decks = decode(midiMessage) {
                        record(decks)
                    }
                    midiMessage.removeAll(keepingCapacity: true)
                }
            } else {
                receiveShortByte(byte)
            }
        }
    }

    func snapshot(demo: Bool) -> Snapshot {
        let now = ProcessInfo.processInfo.systemUptime
        if demo {
            let remaining = 40 - Int(now - started) % 41
            return Snapshot(live: true, decks: [
                Deck(state: "playing", remaining: remaining, remainingPercent: (remaining * 100 + 39) / 40, endOfTrack: remaining <= 30),
                Deck(state: "paused", remaining: nil)
            ])
        }
        if let latest, now - latest.timestamp < 3 {
            return Snapshot(live: true, decks: latest.decks)
        }
        return Snapshot(live: false, decks: [])
    }

    func serve(_ connection: NWConnection, demo: Bool) {
        if traceHTTP { print("Connection from \(connection.endpoint)") }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { connection.cancel() }
        read(connection, buffer: Data(), demo: demo)
    }

    private func read(_ connection: NWConnection, buffer: Data, demo: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, error in
            var request = buffer
            if let data { request.append(data) }
            guard error == nil, request.count <= 8192 else { connection.cancel(); return }
            guard request.range(of: Data("\r\n\r\n".utf8)) != nil,
                  let end = request.range(of: Data("\r\n".utf8)) else {
                if done { connection.cancel() }
                else { self.read(connection, buffer: request, demo: demo) }
                return
            }
            let fields = String(decoding: request[..<end.lowerBound], as: UTF8.self).split(separator: " ")
            let get = fields.count == 3 && fields[0] == "GET"
            let decks = get && fields[1] == "/decks"
            let diagnostics = get && fields[1] == "/diagnostics"
            let valid = decks || diagnostics
            let status = valid ? "200 OK" : "404 Not Found"
            if self.traceHTTP { print("\(connection.endpoint) → \(status)") }
            let body: Data
            if diagnostics {
                body = (try? JSONEncoder().encode([
                    "midiBytes": self.bytesReceived,
                    "deckUpdates": self.framesReceived
                ])) ?? Data()
            } else {
                body = decks ? (try? JSONEncoder().encode(self.snapshot(demo: demo))) ?? Data() : Data()
            }
            var response = Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(body)
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

func fail(_ message: String) -> Never {
    #if BRIDGE_APP
    let alert = NSAlert()
    alert.messageText = "Mixxx Bridge could not start"
    alert.informativeText = message
    alert.alertStyle = .warning
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
    #endif
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let demo = arguments.contains("--demo")
let bus = "Pebble Countdown"
let bridge = Bridge()
bridge.traceHTTP = arguments.contains("--trace-http")

if arguments == ["--self-test"] {
    let frame: [UInt8] = [0xF0, 0x7D, 0x50, 0x43, 1, 3, 1, 1, 7, 22, 0, 0xF7]
    bridge.receiveMIDI(Array(frame.prefix(4)))
    precondition(!bridge.snapshot(demo: false).live)
    bridge.receiveMIDI(Array(frame.dropFirst(4)))
    let snapshot = bridge.snapshot(demo: false)
    precondition(snapshot.decks[0].remaining == 129 && snapshot.decks[1].state == "looping")
    precondition(decode(Array(frame.dropLast())) == nil)
    bridge.latest = (snapshot.decks, bridge.started - 10)
    precondition(!bridge.snapshot(demo: false).live)
    bridge.receiveMIDI([0xE0, 24, 0, 0xB0, 111, 30, 0xB0, 112, 1, 0xB0, 110, 3, 0xE1])
    bridge.receiveMIDI([20, 0, 0xB1, 110, 7])
    let updated = bridge.snapshot(demo: false)
    precondition(updated.decks[0].remaining == 24 && updated.decks[1].state == "looping")
    precondition(updated.decks[0].remainingPercent == 30)
    precondition(updated.decks[0].endOfTrack == true)
    precondition(updated.decks[1].endOfTrack == nil)
    precondition(bridge.framesReceived == 2)
    print("Bridge tests passed")
    exit(0)
}
guard arguments.allSatisfy({ ["--demo", "--trace-http"].contains($0) }) else {
    fail("Usage: swift bridge.swift [--demo] [--trace-http], or swift bridge.swift --self-test")
}

#if BRIDGE_APP
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
#endif

if !demo {
    var client = MIDIClientRef()
    var port = MIDIPortRef()
    guard MIDIClientCreate("Pebble Countdown" as CFString, nil, nil, &client) == noErr else {
        fail("Could not start CoreMIDI")
    }
    var sources: [MIDIEndpointRef] = []
    for index in 0..<MIDIGetNumberOfSources() {
        let source = MIDIGetSource(index)
        var name: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &name) == noErr,
           let display = name?.takeRetainedValue() as String?,
           display == bus || display.hasSuffix(" " + bus) {
            sources.append(source)
        }
    }
    guard sources.count == 1 else {
        fail("Expected one MIDI source named \(bus). Enable the dedicated IAC bus, then retry.")
    }
    guard MIDIInputPortCreateWithBlock(client, "Telemetry" as CFString, &port, { list, _ in
        let firstOffset = MemoryLayout<MIDIPacketList>.offset(of: \.packet)!
        var packet = UnsafeRawPointer(list).advanced(by: firstOffset).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<list.pointee.numPackets {
            let length = Int(packet.pointee.length)
            let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \.data)!
            let data = UnsafeRawPointer(packet).advanced(by: dataOffset).assumingMemoryBound(to: UInt8.self)
            let bytes = Array(UnsafeBufferPointer(start: data, count: length))
            bridge.queue.async { bridge.receiveMIDI(bytes) }
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
    }) == noErr, MIDIPortConnectSource(port, sources[0], nil) == noErr else {
        fail("Could not connect to the IAC bus")
    }
}

let listener = try NWListener(using: .tcp, on: 8765)
listener.stateUpdateHandler = { state in
    if case .ready = state { print("Listening on TCP 8765. Path: /decks") }
    if case .failed(let error) = state {
        #if BRIDGE_APP
        DispatchQueue.main.async {
            fail("Port 8765 could not open (\(error)). If the Terminal bridge is running, stop it with Ctrl+C and then reopen this app.")
        }
        #else
        fail("HTTP listener failed: \(error)")
        #endif
    }
}
listener.newConnectionHandler = { bridge.serve($0, demo: demo) }
listener.start(queue: bridge.queue)
#if BRIDGE_APP
let menu = BridgeMenu(bridge: bridge)
withExtendedLifetime(menu) { application.run() }
#else
dispatchMain()
#endif
