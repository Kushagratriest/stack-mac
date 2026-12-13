import Cocoa
import SwiftUI
import IOKit
import IOKit.ps

// MARK: - Device batteries (460 × 116): hover the resting notch for 0.5 s. Mac (IOKit power sources), mice/keyboards/
// trackpads (their HID battery), AirPods (system_profiler, read only when the strip opens, cached 60 s).

struct IsleDevice: Identifiable, Equatable { var id: String { name }; var name: String; var glyph: String; var level: Int; var charging: Bool }

enum IsleBatteries {
    nonisolated(unsafe) private static var cached: (Date, [IsleDevice])?

    static func read() -> [IsleDevice] {
        if let c = cached, Date().timeIntervalSince(c.0) < 60 { return c.1 }
        var out: [IsleDevice] = []
        // this Mac
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                      (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
                let cap = d[kIOPSCurrentCapacityKey] as? Int ?? 0, mx = max(1, d[kIOPSMaxCapacityKey] as? Int ?? 100)
                out.append(IsleDevice(name: "MacBook", glyph: "battery", level: cap * 100 / mx, charging: d[kIOPSIsChargingKey] as? Bool ?? false))
            }
        }
        // Bluetooth mice, keyboards, trackpads report BatteryPercent in the I/O registry
        var it: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS {
            var s = IOIteratorNext(it)
            while s != 0 {
                if let pct = IORegistryEntryCreateCFProperty(s, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int,
                   let name = IORegistryEntryCreateCFProperty(s, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                   !out.contains(where: { $0.name == name }) {
                    let glyph = name.localizedCaseInsensitiveContains("mouse") || name.localizedCaseInsensitiveContains("trackpad") ? "mouse" : "keyLight"
                    out.append(IsleDevice(name: name, glyph: glyph, level: pct, charging: false))
                }
                IOObjectRelease(s); s = IOIteratorNext(it)
            }
            IOObjectRelease(it)
        }
        // AirPods and other audio devices: system_profiler knows their case/left/right levels
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler"); p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        if (try? p.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let bt = (j["SPBluetoothDataType"] as? [[String: Any]])?.first,
               let connected = bt["device_connected"] as? [[String: Any]] {
                for entry in connected { for (name, v) in entry {
                    guard let d = v as? [String: Any] else { continue }
                    let levels = ["device_batteryLevelLeft", "device_batteryLevelRight", "device_batteryLevelMain", "device_batteryLevel"]
                        .compactMap { (d[$0] as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "")) } }
                    guard let lvl = levels.min(), !out.contains(where: { $0.name == name }) else { continue }
                    out.append(IsleDevice(name: name, glyph: name.localizedCaseInsensitiveContains("pods") ? "airpods" : "speaker", level: lvl, charging: false))
                } }
            }
        }
        cached = (Date(), out)
        return out
    }
}

struct IsleBatteriesCard: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, h: CGFloat
    var body: some View {
        let list = Array(x.devices.prefix(4))
        HStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, d in
                let low = d.level <= 20, c = low ? IsleTint.red : IsleTint.green
                VStack(spacing: 2 * k) {
                    ZStack {
                        Circle().inset(by: 46 * k * 3 / 36).stroke(Color.white.opacity(0.16), lineWidth: 46 * k * 3.4 / 36)
                        Circle().inset(by: 46 * k * 3 / 36).trim(from: 0, to: CGFloat(d.level) / 100)
                            .stroke(c, style: StrokeStyle(lineWidth: 46 * k * 3.4 / 36, lineCap: .round)).rotationEffect(.degrees(-90))
                        Glyph(name: d.glyph, size: 18 * k, color: .white)
                    }
                    .frame(width: 46 * k, height: 46 * k)
                    .overlay(alignment: .bottomTrailing) {
                        if d.charging { Glyph(name: "bolt", size: 10 * k, color: IsleTint.hex(0x032b10)).frame(width: 17 * k, height: 17 * k)
                            .background(Circle().fill(IsleTint.green)).padding(2).background(Circle().fill(.black)).offset(x: 3 * k, y: 2 * k) }
                    }
                    Text("\(d.level)%").font(.system(size: 14 * k, weight: .semibold)).monospacedDigit().padding(.top, 5 * k)
                    Text(d.name).font(.system(size: 11 * k)).foregroundStyle(IsleTint.label(0.55)).lineLimit(1).frame(maxWidth: 100 * k)
                }
                .frame(maxWidth: .infinity)
                .modifier(IsleFx(delay: 0.08 + Double(i) * 0.05))
            }
            if list.isEmpty { Text("No batteries to show").font(.system(size: 12.5 * k)).foregroundStyle(IsleTint.label(0.45)).frame(maxWidth: .infinity) }
        }
        .padding(.vertical, 14 * k).padding(.horizontal, 18 * k)
        .frame(height: h)
    }
}
