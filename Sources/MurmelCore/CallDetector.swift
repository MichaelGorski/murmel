import Foundation

/// A process that macOS knows to use sound.
public struct AudioProcess: Sendable, Equatable {
    public let pid: pid_t
    public let bundleID: String
    public let usesMicrophone: Bool
    public let playsSound: Bool

    public init(pid: pid_t, bundleID: String, usesMicrophone: Bool, playsSound: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.usesMicrophone = usesMicrophone
        self.playsSound = playsSound
    }

    /// All of them except Murmel itself.
    public static func current() -> [AudioProcess] {
        CoreAudioObject.processes().filter { $0.pid != getpid() }.map {
            AudioProcess(pid: $0.pid, bundleID: $0.bundleID, usesMicrophone: $0.usesMicrophone, playsSound: $0.playsSound)
        }
    }

    /// The app that a helper process belongs to: "com.google.Chrome.helper" is "com.google.Chrome".
    public var app: String {
        bundleID.isEmpty ? "pid \(pid)" : bundleID.split(separator: ".").prefix(3).joined(separator: ".")
    }
}

/// Notices calls in any app and browser: the app listens to the microphone and plays sound for some seconds.
/// Dictation apps and voice recorders only listen.
public struct CallDetector: Sendable {
    public enum Event: Sendable, Equatable {
        case began(app: String)
        case ended(app: String)
    }

    private static let settle: TimeInterval = 4
    private static let hangUp: TimeInterval = 10

    private var candidates: [String: TimeInterval] = [:]
    private var call: (app: String, lastHeard: TimeInterval)?
    /// The app in the call, if there is one.
    public var app: String? { call?.app }

    public init() {}

    public mutating func update(_ processes: [AudioProcess], at time: TimeInterval) -> Event? {
        let listening = Set(processes.filter(\.usesMicrophone).map(\.app))
        if let current = call {
            // Muting or a pause in the sound does not end a call.
            if listening.contains(current.app) {
                call?.lastHeard = time
            } else if time - current.lastHeard >= Self.hangUp {
                call = nil
                candidates = [:]
                return .ended(app: current.app)
            }
            return nil
        }
        let calling = listening.intersection(processes.filter(\.playsSound).map(\.app))
        candidates = candidates.filter { calling.contains($0.key) }
        for app in calling where candidates[app] == nil { candidates[app] = time }
        guard let app = candidates.filter({ time - $0.value >= Self.settle }).keys.min() else { return nil }
        call = (app, time)
        return .began(app: app)
    }
}
