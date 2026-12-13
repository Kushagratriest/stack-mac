import Foundation

/// Native messaging host for the Chrome / Edge / Arc extension (`com.isle.bridge`).
/// Protocol: each message is a 4-byte little-endian length, then UTF-8 JSON, on stdin/stdout.
/// It relays state to Isle and commands back to the extension over a Unix socket.
@main
struct BrowserHost {
    static let socketPath = NSHomeDirectory() + "/Library/Application Support/Isle/browser.sock"

    static func main() {
        let isle = IsleSocket(path: socketPath)
        // Commands from Isle (play, pause, seek, pip) go straight to the extension.
        isle.onMessage = { json in write(json) }
        // State from the extension (title, position, duration, playing) goes to Isle.
        while let message = read() { isle.send(message) }
    }

    static func read() -> Data? {
        let header = FileHandle.standardInput.readData(ofLength: 4)
        guard header.count == 4 else { return nil }
        let length = header.withUnsafeBytes { $0.load(as: UInt32.self) }
        return FileHandle.standardInput.readData(ofLength: Int(UInt32(littleEndian: length)))
    }

    static func write(_ data: Data) {
        var length = UInt32(data.count).littleEndian
        FileHandle.standardOutput.write(Data(bytes: &length, count: 4))
        FileHandle.standardOutput.write(data)
    }
}

/// Minimal line-delimited JSON over a Unix domain socket; Isle listens, the host connects.
final class IsleSocket {
    var onMessage: ((Data) -> Void)?
    private let handle: FileHandle?

    init(path: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            path.utf8CString.withUnsafeBytes { buffer.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0.prefix(buffer.count))) }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        handle = connected == 0 ? FileHandle(fileDescriptor: fd, closeOnDealloc: true) : nil
        handle?.readabilityHandler = { [weak self] file in
            let data = file.availableData
            data.split(separator: UInt8(ascii: "\n")).forEach { self?.onMessage?(Data($0)) }
        }
    }

    func send(_ data: Data) { handle?.write(data + Data([UInt8(ascii: "\n")])) }
}
