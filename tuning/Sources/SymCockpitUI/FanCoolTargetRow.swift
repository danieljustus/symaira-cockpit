import SwiftUI
import SymairaTheme
import SymCockpitCore

/// The Cool position's optional "Max avg °C" field, with the live average
/// shown read-only next to it.
///
/// Shown only while Cool is selected: the number applies to no other
/// position, and a field that silently did nothing on Standard or Max would be
/// a lie. Empty means off. The bounds (``FanCoolTarget/range``) are enforced in
/// Core on write and on read; this row refuses an out-of-range entry with a
/// message rather than quietly clamping what the person typed. Owns no logic:
/// the change goes to the agent, which plans it for the user's confirmation.
struct FanCoolTargetRow: View {
    let model: TuneViewModel

    @State private var draft = ""
    @State private var message: String?
    @FocusState private var isFocused: Bool

    private var range: ClosedRange<Double> { FanCoolTarget.range }

    private var rangeText: String {
        "\(Int(range.lowerBound))–\(Int(range.upperBound)) °C"
    }

    private var storedText: String {
        model.fanCoolTarget.map { String(Int($0.rounded())) } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
            HStack(spacing: SymairaSpacing.small) {
                Text(L("Max avg"))
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink2)
                    .lineLimit(1)
                    .fixedSize()

                TextField(L("off"), text: $draft)
                    // The style draws the focus ring; with `.focused` on the
                    // same field it has to be told the focus (FORM-2).
                    .textFieldStyle(.symaira(isFocused: isFocused))
                    .symairaText(.monoSmall)
                    .foregroundStyle(SymairaTokens.ink)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 56)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onChange(of: isFocused) { _, focused in
                        if !focused { commit() }
                    }
                    .accessibilityLabel(L("Cool maximum average temperature in degrees Celsius"))
                    .accessibilityHint(L("Empty turns it off. %@.", rangeText))
                    .accessibilityIdentifier("fan-cool-target-field")
                    .help(L("Adds cooling when the average CPU and GPU cluster temperature nears this value. Leave empty to turn it off. Allowed: %@.", rangeText))

                Text("°C")
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink2)
                    .lineLimit(1)
                    .fixedSize()

                Spacer(minLength: SymairaSpacing.small)

                if let average = model.fanAverageClusterCelsius {
                    Text(L("now %d °C", Int(average.rounded())))
                        .symairaText(.monoSmall)
                        .monospacedDigit()
                        .foregroundStyle(SymairaTokens.ink3)
                        .lineLimit(1)
                        .accessibilityLabel(L("Current average cluster temperature %d degrees Celsius", Int(average.rounded())))
                }
            }

            if let message {
                Text(message)
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.critical)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("Adds cooling near this average CPU/GPU temperature. %@, empty = off.", rangeText))
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { draft = storedText }
        .onChange(of: model.fanCoolTarget) { _, _ in
            // Adopt an externally applied value (CLI, another window), but
            // never overwrite what the person is typing.
            if !isFocused { draft = storedText }
        }
    }

    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        if text == storedText { message = nil; return }
        let target: Double?
        if text.isEmpty {
            target = nil
        } else if let whole = Int(text), FanCoolTarget.isWithinRange(Double(whole)) {
            target = Double(whole)
        } else {
            message = L("Enter a whole number from %d to %d, or leave it empty.", Int(range.lowerBound), Int(range.upperBound))
            draft = storedText
            return
        }
        message = nil
        Task { await model.requestFanCoolTarget(target) }
    }
}
