import Darwin
import Foundation
import MurmelCore

/// `Murmel --check < speech.pcm` proves inside the sandbox that the models run and that the network does not.
/// Reads 16 kHz mono 16 bit samples and exits with 1 when something is wrong.
enum SelfCheck {
    static func run() async -> Never {
        var failed = false
        func report(_ name: String, _ ok: Bool, _ detail: String) {
            print("\(ok ? "ok  " : "FAIL") \(name): \(detail)")
            if !ok { failed = true }
        }

        let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        report("sandbox", isSandboxed, isSandboxed ? "on" : "off")
        for (name, address, port) in [("internet", "1.1.1.1", 443), ("this Mac", "127.0.0.1", 80)] {
            let code = connect(address, UInt16(port))
            report("network, \(name)", code == EPERM, code == 0 ? "connected" : String(cString: strerror(code)))
        }
        do {
            let engines = Engines()
            let start = ContinuousClock.now
            try await engines.warmUp()
            report("models", true, "ready after \(ContinuousClock.now - start)")
            let samples = WaveFile.samples(pcm: FileHandle.standardInput.readDataToEndOfFile())
            if !samples.isEmpty {
                let start = ContinuousClock.now
                let raw = try await engines.speech().transcribe(samples)
                let text = await Cleanup.run(raw, on: try await engines.cleanup())
                report("dictation", !text.isEmpty, "\(ContinuousClock.now - start) \(raw) -> \(text)")
            }
        } catch {
            report("models", false, error.localizedDescription)
        }
        exit(failed ? 1 : 0)
    }

    /// 0 when the connection was possible, otherwise the error number.
    private static func connect(_ host: String, _ port: UInt16) -> Int32 {
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        guard handle >= 0 else { return errno }
        defer { close(handle) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &address.sin_addr)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0 ? 0 : errno
    }
}
