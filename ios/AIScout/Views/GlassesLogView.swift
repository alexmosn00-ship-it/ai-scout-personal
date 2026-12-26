import SwiftUI

/// Settings → «Журнал обмена с очками»: the raw exchange with the glasses,
/// for sharing when a hardware test fails (docs/TEST-PLAN.md HW-*).
struct GlassesLogView: View {
    @ObservedObject private var log = GlassesLog.shared

    var body: some View {
        List {
            Section {
                Text(L10n.t("glassesLog.hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                if log.lines.isEmpty {
                    Text(L10n.t("glassesLog.empty"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(log.lines.enumerated().reversed()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(L10n.t("glassesLog.title"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: log.text) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(log.lines.isEmpty)
                Button(L10n.t("glassesLog.clear"), role: .destructive) {
                    log.clear()
                }
                .disabled(log.lines.isEmpty)
            }
        }
    }
}
