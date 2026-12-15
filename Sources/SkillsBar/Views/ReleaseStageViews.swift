import AppKit
import SwiftUI

private enum SkillsBarMotion {
    static let feedback = Animation.easeOut(duration: 0.12)
    static let candidateRefresh = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let tesslRefresh = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
}

struct PipelineStageGrid: View {
    let candidate: PipelineCandidate
    @ObservedObject var selection: FocusNavigatorModel
    var onOpen: (() -> Void)? = nil
    @FocusState private var focusedStage: PipelineStage?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
            ForEach(candidate.orderedReceipts, id: \.stage) { receipt in
                PipelineStageCell(
                    receipt: receipt,
                    isSelected: selection.selectedStage == receipt.stage,
                    isCurrent: candidate.activeReceipt?.stage == receipt.stage,
                    isFocused: focusedStage == receipt.stage
                ) {
                    selection.select(receipt.stage)
                    onOpen?()
                }
                .focused($focusedStage, equals: receipt.stage)
            }
        }
        .onMoveCommand { direction in
            guard let stage = focusedStage,
                  let next = selection.moveFocus(from: stage, direction: direction)
            else { return }
            focusedStage = next
        }
    }
}

private struct PipelineStageCell: View {
    @Environment(\.colorScheme) private var colorScheme
    let receipt: PipelineStageReceipt
    let isSelected: Bool
    let isCurrent: Bool
    let isFocused: Bool
    let action: () -> Void

    private var tint: Color {
        .focusActionBlue
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    HStack {
                    Text(String(format: "%02d", receipt.stage.number))
                        .releaseFont(14, weight: .regular, relativeTo: .caption)
                        .monospacedDigit()
                    Spacer()
                    }
                    Image(systemName: receipt.evidenceStatus.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(receipt.evidenceStatus.iconColor(in: colorScheme))
                }
                Text(receipt.stage.compactTitle)
                    .releaseFont(13, weight: .regular, relativeTo: .caption)
                    .foregroundStyle(receipt.evidenceStatus.iconColor(in: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(isSelected ? tint.opacity(0.08) : Color.primary.opacity(0.012), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? tint.opacity(0.85) : Color.releaseBorderSubtle, lineWidth: isSelected ? 1.5 : 1))
            .overlay(RoundedRectangle(cornerRadius: 6).inset(by: 3).stroke(isFocused ? Color.primary : .clear, lineWidth: 2).allowsHitTesting(false))
        }
        .buttonStyle(FocusStageButtonStyle())
        .accessibilityLabel("Stage \(receipt.stage.number), \(receipt.stage.title), \(receipt.evidenceStatus.label)\(isCurrent ? ", next required" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("\(receipt.stage.title) · \(receipt.evidenceStatus.label)")
    }
}

struct SelectedStageDetail: View {
    @ScaledMetric(relativeTo: .caption) private var statusHeight = 26.0
    @ScaledMetric(relativeTo: .body) private var explanationHeight = 38.0
    let receipt: PipelineStageReceipt
    let activeStage: PipelineStage?
    let stageCount: Int
    let securityBadge: String

    private var detailText: String {
        if receipt.stage == .securityReview,
           receipt.evidenceStatus == .reviewRequired,
           receipt.nextAction.contains("full governed security receipt is missing or malformed") {
            return "Full security receipt missing or malformed.\nInspect findings before continuing."
        }
        return GateDiagnosticPresentation.summary(receipt.nextAction)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("Gate \(String(format: "%02d", receipt.stage.number)) / \(String(format: "%02d", stageCount))")
                    .monospacedDigit()
                Spacer(minLength: 8)
                if let activeStage {
                    Text(activeStage == receipt.stage ? "Next required" : "Next required: Gate \(String(format: "%02d", activeStage.number))")
                } else {
                    Text("All stages passed")
                }
            }
            .releaseFont(12, weight: .regular, relativeTo: .caption)
            .foregroundStyle(.bodyText)
            Text(receipt.stage.title)
                .releaseFont(19, weight: .medium, relativeTo: .headline)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if receipt.stage == .securityReview, !securityBadge.isEmpty,
                   !GateDiagnosticPresentation.containsTraceback(securityBadge) {
                    SeverityBadges(labels: securityBadge)
                } else {
                    Label(receipt.evidenceStatus.label, systemImage: receipt.evidenceStatus.symbol)
                        .releaseFont(13, weight: .medium, relativeTo: .subheadline)
                }
            }
            .frame(minHeight: statusHeight, alignment: .leading)
            Text(detailText)
                .releaseFont(13, weight: .regular, relativeTo: .body)
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: explanationHeight, alignment: .topLeading)
                .accessibilityLabel(detailText)
            if GateDiagnosticPresentation.containsTraceback(receipt.nextAction) {
                DisclosureGroup("Diagnostic details") {
                    Text(receipt.nextAction)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !receipt.command.isEmpty {
                CommandAction(receipt: receipt)
            } else {
                Text("No command available for this stage")
                    .releaseFont(12, weight: .regular, relativeTo: .caption)
                    .foregroundStyle(.bodyText)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum GateDiagnosticPresentation {
    static func containsTraceback(_ text: String) -> Bool {
        text.contains("Traceback (most recent call last)")
    }

    static func summary(_ text: String) -> String {
        containsTraceback(text)
            ? "The local evidence check failed. Inspect the diagnostic details and rerun the command after resolving the error."
            : text
    }
}

private struct SeverityBadges: View {
    let labels: String

    private var values: [String] {
        labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { badges }
            VStack(alignment: .leading, spacing: 6) { badges }
        }
    }

    @ViewBuilder private var badges: some View {
        ForEach(values, id: \.self) { label in
            StatusBadge(text: label, tone: .warning, prominence: .strong)
        }
    }
}

@MainActor
private final class CommandDisclosureModel: ObservableObject {
    @Published var isExpanded = false
}

struct CommandDisclosureText: Equatable {
    let stageTitle: String
    let isExpanded: Bool

    var title: String { isExpanded ? "Hide command" : "Show command" }
    var accessibilityLabel: String { "\(title), \(stageTitle)" }
    var accessibilityValue: String { isExpanded ? "Expanded" : "Collapsed" }
}

private struct CommandAction: View {
    let receipt: PipelineStageReceipt
    @StateObject private var disclosure = CommandDisclosureModel()

    private var text: CommandDisclosureText {
        CommandDisclosureText(stageTitle: receipt.stage.title, isExpanded: disclosure.isExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 12) {
                Button {
                    disclosure.isExpanded.toggle()
                } label: {
                    Label(text.title, systemImage: disclosure.isExpanded ? "chevron.down" : "chevron.right")
                        .releaseFont(13, weight: .regular, relativeTo: .subheadline)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FocusStageButtonStyle())
                .accessibilityLabel(text.accessibilityLabel)
                .accessibilityValue(text.accessibilityValue)
                .help(disclosure.isExpanded
                    ? "Hide the \(receipt.stage.title.lowercased()) command"
                    : "Inspect the full \(receipt.stage.title.lowercased()) command")
                Spacer(minLength: 0)
                GateCopyButton(receipt: receipt)
            }
            if disclosure.isExpanded {
                Text(receipt.command)
                    .releaseFont(12, weight: .regular, design: .monospaced, relativeTo: .caption)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.releaseSurface, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

private extension PipelineEvidenceStatus {
    var symbol: String {
        switch self {
        case .passed: return "checkmark.circle.fill"
        case .reviewRequired: return "exclamationmark.triangle.fill"
        case .blocked: return "xmark.octagon.fill"
        case .held: return "pause.circle.fill"
        case .unproven: return "minus.circle.fill"
        case .stale: return "clock.badge.exclamationmark"
        }
    }

    func iconColor(in colorScheme: ColorScheme) -> Color {
        if self == .held || self == .unproven { return .primary }
        guard colorScheme == .light else { return self == .stale ? .warningAccent : tone.color }
        switch self {
        case .passed: return Color(red: 0.08, green: 0.46, blue: 0.20)
        case .reviewRequired, .stale: return .focusWarningInk
        case .blocked: return Color(red: 0.72, green: 0.12, blue: 0.10)
        case .held, .unproven: return .secondary
        }
    }
}

struct FocusStageButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var interaction = SurfaceInteraction()

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary)
                    .opacity(configuration.isPressed ? 0.10 : (interaction.isHovered && isEnabled ? 0.04 : 0))
                    .animation(reduceMotion ? nil : SkillsBarMotion.feedback, value: interaction.isHovered)
                    .allowsHitTesting(false)
            }
            .opacity(configuration.isPressed ? 0.82 : 1)
            .onHover { interaction.isHovered = $0 }
    }
}

@MainActor
private final class SurfaceInteraction: ObservableObject {
    @Published var isHovered = false
}

private struct GateCopyButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let receipt: PipelineStageReceipt
    @ObservedObject private var feedback = CopyFeedbackModel.shared
    private var copyError: String? { feedback.error(for: receipt.command) }

    var body: some View {
        Button {
            feedback.copy(receipt.command)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: copyError != nil ? "exclamationmark.circle" : (feedback.copiedCommand == receipt.command ? "checkmark" : "doc.on.clipboard"))
                    .frame(width: 18)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : SkillsBarMotion.feedback, value: feedback.copiedCommand)
                Text(copyError != nil ? "Retry copy" : (feedback.copiedCommand == receipt.command ? "Copied" : "Copy command"))
                    .frame(minWidth: 104, alignment: .leading)
            }
            .releaseFont(14, weight: .regular, relativeTo: .caption)
            .frame(minWidth: 132)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 8))
        .tint(.focusActionBlue)
        .help(copyError ?? "Copy the full \(receipt.stage.title.lowercased()) command")
        .accessibilityLabel("Copy the full \(receipt.stage.title.lowercased()) command")
        .accessibilityValue(copyError ?? (feedback.copiedCommand == receipt.command ? "Copied" : "Copies without executing"))
    }
}
