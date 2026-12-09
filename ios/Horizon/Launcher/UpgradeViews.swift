import SwiftUI
import UIKit

// MARK: - Launcher selector

/// IZON / AIR at the top of the window. The active one is lilac and says ACTIVE; the other keeps
/// its own worlds, settings and controls untouched.
struct LauncherSelector: View {
    @EnvironmentObject var hub: LauncherHub

    var body: some View {
        HStack(spacing: 3) {
            ForEach(LauncherKind.allCases) { kind in
                let active = hub.kind == kind
                Button {
                    guard !active else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeOut(duration: 0.15)) { hub.select(kind) }
                } label: {
                    HStack(spacing: 7) {
                        Text(kind.title)
                            .font(HZ.sans(14, .semibold))
                            .foregroundStyle(active ? HZ.ink : HZ.muted)
                        if active {
                            Text("ACTIVE")
                                .font(HZ.mono(8)).kerning(0.5)
                                .foregroundStyle(HZ.accentText)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(HZ.accent.opacity(0.16), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 32)
                    .background(active ? HZ.raised : .clear, in: Capsule())
                    .overlay(Capsule().stroke(active ? HZ.accent.opacity(0.55) : .clear, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(kind.title) launcher\(active ? ", active" : "")")
            }
        }
        .padding(3)
        .background(HZ.pill, in: Capsule())
    }
}

// MARK: - Frame rate

/// The first-run question, shown only on a display that can really present 120 Hz.
struct FrameRatePrompt: View {
    @EnvironmentObject var settings: LauncherSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Eyebrow(text: "ProMotion display")
                Text("Your device supports up to 120 FPS. Which frame rate would you prefer?")
                    .font(HZ.sans(24, .medium)).foregroundStyle(HZ.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("120 FPS feels smoother and uses more battery and heat. 60 FPS holds longer sessions and steadier frame times. You can change this later in Settings.")
                    .font(HZ.sans(13)).foregroundStyle(HZ.muted).lineSpacing(3)
                HStack(spacing: 10) {
                    Button { choose(120) } label: { Text("120 FPS").frame(minWidth: 100) }
                        .buttonStyle(HZButton(kind: .accent))
                    Button { choose(60) } label: { Text("60 FPS").frame(minWidth: 100) }
                        .buttonStyle(HZButton(kind: .pill))
                }
                .padding(.top, 6)
                if let limitation = settings.frameRateDecision.limitation {
                    Text(limitation).font(HZ.sans(11)).foregroundStyle(HZ.warn)
                }
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: 520, alignment: .leading)
        }
        .interactiveDismissDisabled()
    }

    private func choose(_ rate: Int) {
        settings.setFrameRate(rate)
        dismiss()
    }
}

/// 60 / 120 in Settings and on the Play page. 120 is offered only when the display reports it.
struct FrameRateControl: View {
    @EnvironmentObject var settings: LauncherSettings

    var body: some View {
        let decision = settings.frameRateDecision
        HStack(spacing: 8) {
            ForEach([60, 120], id: \.self) { rate in
                let available = rate == 60 || decision.supports120
                let chosen = settings.effectiveTargetFps == rate
                Button { settings.setFrameRate(rate) } label: {
                    Text("\(rate) FPS")
                        .font(HZ.sans(12, .medium))
                        .foregroundStyle(chosen ? HZ.onAccent : HZ.ink)
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(chosen ? HZ.accent : HZ.pill, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!available)
                .opacity(available ? 1 : 0.4)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Optimisation

struct OptimizationSheet: View {
    let plan: OptimizationPlan
    @EnvironmentObject var model: LauncherModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let facts = DeviceProbe.current()
        ZStack {
            HZ.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        PageHead(title: "Optimized for this device", subtitle: plan.summary)
                        Button("Done") { dismiss() }.buttonStyle(HZButton(kind: .pill))
                    }
                    Text("Detected: \(facts.modelName) · \(facts.chip) · \(facts.cpuCores) cores · \(String(format: "%.0f", facts.memoryGiB)) GB memory · \(facts.maxRefreshRate) Hz")
                        .font(HZ.sans(12)).foregroundStyle(HZ.muted)
                    Hairline()
                    ForEach(plan.changes) { change in
                        NumberedRow(number: 0, title: change.label,
                                    detail: "\(change.from) → \(change.to) · \(change.reason)") {
                            Text(change.appliesLive ? "LIVE" : "NEXT LAUNCH")
                                .font(HZ.mono(9)).foregroundStyle(change.appliesLive ? HZ.ready : HZ.faint)
                        }
                    }
                    if plan.changes.isEmpty {
                        Text("The current configuration already matches this device.")
                            .font(HZ.sans(13)).foregroundStyle(HZ.muted).padding(.vertical, 12)
                    }
                    HStack(spacing: 10) {
                        Button("Restore previous configuration") {
                            _ = model.restoreOptimization()
                            dismiss()
                        }
                        .buttonStyle(HZButton(kind: .pill))
                        .disabled(!model.canRestoreOptimization)
                        Spacer()
                    }
                    .padding(.top, 10)
                }
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
            }
        }
    }
}

// MARK: - Assistant

struct AssistantSheet: View {
    @EnvironmentObject var model: LauncherModel
    @Environment(\.dismiss) private var dismiss
    @State private var report: PerformanceReport?
    @State private var busy = false
    @State private var applied: String?
    @State private var errors: [String] = []

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        PageHead(title: "AI Optimize FPS",
                                 subtitle: "On-device analysis of the game's own frame timings. No cloud, no account, nothing runs while this sheet is closed.")
                        Button("Done") { dismiss() }.buttonStyle(HZButton(kind: .pill))
                    }
                    if model.noAI {
                        Text("No AI is on for this launcher. Turn it off in Settings to use the assistant.")
                            .font(HZ.sans(13)).foregroundStyle(HZ.warn)
                    } else if busy {
                        HStack(spacing: 10) { ProgressView(); Text("Measuring…").font(HZ.sans(13)).foregroundStyle(HZ.muted) }
                            .padding(.vertical, 20)
                    } else if let report {
                        Text(report.measured ? report.bottleneck.label.uppercased() : "DEVICE CHECK")
                            .font(HZ.mono(11)).kerning(0.6).foregroundStyle(HZ.accentText)
                        Text(report.headline).font(HZ.sans(20, .medium)).foregroundStyle(HZ.ink)
                        Hairline()
                        ForEach(report.findings) { finding in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(finding.title).font(HZ.sans(13, .medium))
                                    .foregroundStyle(color(finding.severity))
                                Text(finding.detail).font(HZ.sans(12)).foregroundStyle(HZ.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 6)
                        }
                        if !report.recommendations.isEmpty {
                            Hairline()
                            Text("RECOMMENDED").font(HZ.mono(11)).kerning(0.6).foregroundStyle(HZ.faint)
                            ForEach(report.recommendations) { recommendation in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(recommendation.title).font(HZ.sans(14, .medium)).foregroundStyle(HZ.ink)
                                    Text(recommendation.detail).font(HZ.sans(12)).foregroundStyle(HZ.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                    ForEach(recommendation.changes) { change in
                                        Text("\(change.label): \(change.from) → \(change.to)\(change.appliesLive ? " · live" : " · next launch")")
                                            .font(HZ.mono(10)).foregroundStyle(HZ.faint)
                                    }
                                }
                                .padding(.vertical, 7)
                            }
                            if !report.mergedChanges.isEmpty {
                                Button {
                                    apply(report.mergedChanges)
                                } label: {
                                    Text("Apply safe changes").frame(minWidth: 140)
                                }
                                .buttonStyle(HZButton(kind: .accent))
                                .disabled(busy)
                            }
                        }
                        if let applied {
                            Text(applied).font(HZ.sans(12)).foregroundStyle(HZ.ready)
                        }
                        ForEach(errors, id: \.self) { error in
                            Text(error).font(HZ.sans(12)).foregroundStyle(HZ.danger)
                        }
                    }
                    HStack(spacing: 10) {
                        Button("Analyze again") { analyze() }.buttonStyle(HZButton(kind: .pill)).disabled(busy)
                        Spacer()
                    }
                    .padding(.top, 8)
                }
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
            }
        }
        .task { if report == nil { analyze() } }
    }

    private func analyze() {
        guard !busy else { return }
        busy = true
        applied = nil
        errors = []
        Task {
            let result = await model.analyzePerformance()
            report = result
            busy = false
        }
    }

    private func apply(_ changes: [SettingChange]) {
        busy = true
        applied = nil
        errors = []
        Task {
            errors = await model.apply(changes: changes)
            applied = errors.isEmpty ? "Applied. Changes marked next launch take effect when you next play." : nil
            busy = false
        }
    }

    private func color(_ severity: FindingSeverity) -> Color {
        switch severity {
        case .info: return HZ.ink
        case .warning: return HZ.warn
        case .critical: return HZ.danger
        }
    }
}
