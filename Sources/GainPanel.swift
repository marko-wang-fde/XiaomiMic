import AppKit
import SwiftUI

// Float over the target text editor without taking focus away from dictation.
final class GainPanel {
    private let panel: NSPanel

    init(_ gain: MicrophoneGain) {
        let view = NSHostingView(rootView: GainControls(gain: gain))
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                        styleMask: [.titled, .closable, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.title = "小米麦 · 话筒增益"
        panel.contentView = view
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.center()
        panel.setFrameAutosaveName("XiaomiMicGainPanel")
    }

    func show() { panel.orderFrontRegardless() }
}

struct GainControls: View {
    @ObservedObject var gain: MicrophoneGain
    private var peak: String {
        guard gain.meter.peak != nil else { return "—" }
        guard let value = gain.meter.peakDB else { return "静音" }
        return value > -0.05 ? "0.0 dBFS" : String(format: "%.1f dBFS", value)
    }
    private var hint: String {
        if gain.meter.overloaded { return "声音出现削波，请降低增益后再试。" }
        if gain.recording { return "正在听写，调整会即时生效。" }
        if let peak = gain.meter.peakDB {
            if peak > -3 { return "峰值接近上限，建议不要再提高增益。" }
            if peak < -18 { return "声音偏小时可提高 3 dB，再说一句试试。" }
            return "已自动保存，仅调整遥控器的语音输入。"
        }
        if gain.meter.peak == 0 { return "没有检测到声音，请靠近话筒再试。" }
        return "点入文本框，按住遥控器语音键试说。"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("话筒增益", systemImage: "mic.fill").font(.headline)
                Spacer()
                Text(gain.label).font(.system(size: 22, weight: .semibold))
                    .monospacedDigit().foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 2) {
                Slider(value: SwiftUI.Binding(get: { gain.decibels }, set: { gain.set($0) }),
                       in: MicrophoneGain.range, step: 1)
                    .accessibilityLabel("话筒增益")
                    .accessibilityValue(gain.label)
                HStack {
                    Text("−24 dB")
                    Spacer()
                    Text("0 dB")
                    Spacer()
                    Text("+24 dB")
                }.font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("−3 dB") { gain.set(gain.decibels - 3) }
                    .disabled(gain.decibels <= MicrophoneGain.range.lowerBound)
                Spacer()
                Button("恢复原声") { gain.set(0) }.disabled(gain.decibels == 0)
                Spacer()
                Button("+3 dB") { gain.set(gain.decibels + 3) }
                    .disabled(gain.decibels >= MicrophoneGain.range.upperBound)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(gain.recording ? "本次峰值" : "上次峰值")
                    Spacer()
                    Text(peak).monospacedDigit()
                }.font(.callout)
                GeometryReader { proxy in
                    let fraction = min(1, max(0, ((gain.meter.peakDB ?? -60) + 60) / 60))
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(gain.meter.overloaded ? Color.red : Color.green)
                        .frame(width: proxy.size.width * fraction)
                }.frame(height: 6).accessibilityHidden(true)
                Text(hint).font(.callout)
                    .foregroundStyle(gain.meter.overloaded ? Color.red : Color.secondary)
            }
        }
        .padding(20).frame(width: 344)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
