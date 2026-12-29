import Foundation
import Combine

// The RC003 decoder and the controls both run on the main queue.
// Keep meter data in memory only. Each press starts a new peak measurement.
final class MicrophoneGain: ObservableObject {
    static let range = -24.0...24.0
    static let key = "microphoneGainDB"
    static let defaultDB = 12.0
    private let defaults: UserDefaults
    @Published private(set) var decibels: Double
    @Published private(set) var recording = false
    @Published private(set) var meter = Meter()
    private var previous: Double
    private var target: Double
    private var measurement = Meter()
    private var lastUpdate = 0.0
    var changed: () -> Void = {}

    struct Meter: Equatable {
        var peak: Int?
        var overloaded = false
        var peakDB: Double? {
            guard let peak, peak > 0 else { return nil }
            return 20 * log10(Double(peak) / 32768)
        }
    }

    static func bounded(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(range.upperBound, max(range.lowerBound, value.rounded()))
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.object(forKey: Self.key)
        let value = saved == nil ? Self.defaultDB : Self.bounded((saved as? NSNumber)?.doubleValue ?? 0)
        decibels = value
        target = pow(10, value / 20)
        previous = target
    }

    var label: String { (decibels > 0 ? "+" : "") + String(Int(decibels)) + " dB" }

    func set(_ value: Double) {
        let next = Self.bounded(value)
        guard next != decibels else { return }
        decibels = next
        target = pow(10, next / 20)
        defaults.set(next, forKey: Self.key)
        if !recording {
            previous = target
            meter = Meter()
        }
        changed()
    }

    func begin() {
        previous = target
        measurement = Meter()
        meter = measurement
        lastUpdate = 0
        recording = true
    }

    func process(_ input: [Int16]) -> [Int16] {
        guard !input.isEmpty else { return [] }
        let result = PCMPostprocessor.process(input, from: previous, to: target, meter: &measurement)
        previous = target
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastUpdate >= 0.06 {
            if meter != measurement { meter = measurement }
            lastUpdate = now
        }
        return result
    }

    func end() {
        guard recording else { return }
        meter = measurement
        recording = false
    }
}
