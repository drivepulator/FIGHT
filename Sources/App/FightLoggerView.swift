import SwiftUI

/// Full control panel for the FIGHT Logger.
/// Shows live status, ring-buffer fill, download controls and maintenance commands.
struct FightLoggerView: View {
    @EnvironmentObject var ble: BLEHeartRateManager
    @Environment(\.dismiss) private var dismiss

    private static let bufferCapacity = 16_000

    @State private var downloadSince = Calendar.current.startOfDay(for: Date())
    @State private var downloadResult: DownloadResult?
    @State private var showClearConfirm = false
    @State private var showForgetConfirm = false

    private struct DownloadResult {
        let count: Int
        let earliest: Date?
        let latest: Date?
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if ble.loggerStatus?.bandConnected == false {
                    bandSearchBanner
                }
                statusGrid
                bufferGauge
                if ble.isLogger { downloadSection }
                maintenanceSection
            }
            .padding()
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("FIGHT Logger")
        .navigationBarTitleDisplayMode(.large)
    }

    // MARK: Band search banner

    private var bandSearchBanner: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Logger can't find your strap")
                    .font(.headline)
            }
            Text("The logger scans for the nearest active strap. Make sure you're wearing it and that the electrodes are moist.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                ble.loggerForgetBand()
            } label: {
                Label("Scan for strap now", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(16)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Color.orange.opacity(0.3), lineWidth: 1))
    }

    // MARK: Status grid

    private var statusGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statusCard(icon: bandIcon, iconColor: bandColor, title: "Band",
                       value: bandLabel, detail: rssiDetail)
            statusCard(icon: batteryIcon, iconColor: batteryColor, title: "Battery",
                       value: batteryLabel, detail: nil)
            statusCard(icon: "clock.fill",
                       iconColor: (ble.loggerStatus?.clockSet == true) ? .green : .orange,
                       title: "Clock",
                       value: (ble.loggerStatus?.clockSet == true) ? "Synced" : "Not synced",
                       detail: nil)
            statusCard(icon: "waveform.path.ecg", iconColor: Theme.red, title: "Logged",
                       value: storedLabel, detail: timeSpanLabel)
        }
    }

    private func statusCard(icon: String, iconColor: Color, title: String,
                             value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.bold))
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    // MARK: Buffer gauge

    private var bufferGauge: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ring buffer")
                    .font(.headline)
                Spacer()
                Text("\(ble.loggerStatus?.storedReadings ?? 0) / \(Self.bufferCapacity)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.systemFill)).frame(height: 12)
                    Capsule()
                        .fill(bufferFillGradient)
                        .frame(width: max(12, geo.size.width * bufferFraction), height: 12)
                        .animation(.easeOut(duration: 0.5), value: bufferFraction)
                }
            }
            .frame(height: 12)

            HStack {
                Text(String(format: "%.0f%% full", bufferFraction * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(timeSpanLabel ?? "nothing logged yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if bufferFraction > 0.85 {
                Label("Buffer nearly full — start a session or download to avoid losing old readings.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    // MARK: Download section

    private var downloadSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Download readings")
                .font(.headline)

            if ble.loggerDownloading {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.red)
                    Text("Downloading… \(ble.loggerIncomingCount) readings")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Group {
                    if let r = downloadResult {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(r.count) readings downloaded")
                                    .font(.subheadline.weight(.semibold))
                                if let e = r.earliest, let l = r.latest {
                                    Text("\(e.formatted(.dateTime.month().day().hour().minute())) – \(l.formatted(.dateTime.hour().minute()))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.bottom, 4)
                    }

                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Since")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            DatePicker("", selection: $downloadSince, in: ...Date(),
                                       displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden()
                                .tint(Theme.red)
                        }
                        Spacer()
                        Button { startDownload(since: downloadSince) } label: {
                            Label("Get readings", systemImage: "arrow.down.circle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.red)
                        .disabled(isRecording)
                    }

                    Button { startDownload(since: Date(timeIntervalSince1970: 0)) } label: {
                        Label("Get everything on the logger", systemImage: "square.and.arrow.down.fill")
                            .font(.caption)
                    }
                    .foregroundStyle(Theme.red)
                    .disabled(isRecording)

                    if isRecording {
                        Label("End your session to download manually.", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    // MARK: Maintenance

    private var maintenanceSection: some View {
        VStack(spacing: 0) {
            maintenanceRow(icon: "clock.arrow.2.circlepath", label: "Sync clock now",
                           color: .blue) {
                ble.loggerSyncClock()
            }

            Divider().padding(.leading, 48)

            maintenanceRow(icon: "arrow.triangle.2.circlepath",
                           label: "Pair a different band", color: .orange) {
                showForgetConfirm = true
            }
            .confirmationDialog("Forget this strap?", isPresented: $showForgetConfirm,
                                titleVisibility: .visible) {
                Button("Forget and scan for nearest strap", role: .destructive) {
                    ble.loggerForgetBand()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The logger drops its current pairing and immediately scans for the nearest active strap. Your stored readings are kept.")
            }

            Divider().padding(.leading, 48)

            maintenanceRow(icon: "trash", label: "Clear all stored readings",
                           color: .red) {
                showClearConfirm = true
            }
            .confirmationDialog("Clear the logger?", isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button("Clear \(ble.loggerStatus?.storedReadings ?? 0) readings", role: .destructive) {
                    ble.loggerClearLog()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All stored readings are deleted. The logger keeps recording after clearing. This can't be undone.")
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private func maintenanceRow(icon: String, label: String, color: Color,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(color)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    // MARK: Computed helpers

    private var isRecording: Bool { WorkoutSession.shared?.isRecording == true }

    private var bandIcon: String {
        guard let s = ble.loggerStatus else { return "questionmark.circle" }
        return s.bandConnected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private var bandColor: Color {
        guard let s = ble.loggerStatus else { return .secondary }
        return s.bandConnected ? .green : .orange
    }

    private var bandLabel: String {
        guard let s = ble.loggerStatus else { return "–" }
        return s.bandConnected ? "Connected" : "Searching…"
    }

    private var rssiDetail: String? {
        guard let s = ble.loggerStatus, s.bandConnected else { return nil }
        let r = s.bandRSSI
        if r > -60 { return "Strong signal (\(r) dBm)" }
        if r > -72 { return "Fair signal (\(r) dBm)" }
        return "Weak signal (\(r) dBm)"
    }

    private var batteryIcon: String {
        let p = ble.loggerStatus?.batteryPercent ?? 100
        if p > 75 { return "battery.100" }
        if p > 50 { return "battery.75" }
        if p > 25 { return "battery.50" }
        return "battery.25"
    }

    private var batteryColor: Color {
        let p = ble.loggerStatus?.batteryPercent ?? 100
        if p > 50 { return .green }
        if p > 20 { return .yellow }
        return .red
    }

    private var batteryLabel: String {
        guard let s = ble.loggerStatus else { return "–" }
        return "\(s.batteryPercent)%"
    }

    private var storedLabel: String {
        guard let s = ble.loggerStatus else { return "–" }
        return s.storedReadings == 0 ? "Empty" : "\(s.storedReadings)"
    }

    private var timeSpanLabel: String? {
        let count = ble.loggerStatus?.storedReadings ?? 0
        guard count > 0 else { return nil }
        let minutes = count / 60
        if minutes == 0 { return "< 1 min" }
        if minutes < 60 { return "~\(minutes) min" }
        return String(format: "~%.1f h", Double(minutes) / 60.0)
    }

    private var bufferFraction: Double {
        let n = ble.loggerStatus?.storedReadings ?? 0
        return Double(n) / Double(Self.bufferCapacity)
    }

    private var bufferFillGradient: LinearGradient {
        let fraction = bufferFraction
        let start: Color = fraction > 0.85 ? .orange : Theme.red
        let end: Color = fraction > 0.85 ? .red : Theme.red.opacity(0.75)
        return LinearGradient(colors: [start, end], startPoint: .leading, endPoint: .trailing)
    }

    // MARK: Download action

    private func startDownload(since: Date) {
        guard !ble.loggerDownloading, !isRecording else { return }
        downloadResult = nil
        ble.onLoggerReadings = { [ble] readings in
            let sorted = readings.sorted(by: { $0.time < $1.time })
            self.downloadResult = DownloadResult(
                count: readings.count,
                earliest: sorted.first?.time,
                latest: sorted.last?.time
            )
            ble.onLoggerReadings = nil
        }
        ble.requestLoggerReadings(since: since)
    }
}
