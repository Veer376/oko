import AppKit
import SwiftUI

/// One severity treatment for the notch and panel. Each host supplies its
/// text renderer so links, selection and typography keep their local policy.
public struct SignatureIssueRow<Message: View>: View {
    private let warning: Bool
    private let color: Color
    private let message: Message

    public init(warning: Bool = false, color: Color? = nil, @ViewBuilder message: () -> Message) {
        self.warning = warning
        self.color = color ?? Color(nsColor: warning ? IslandDesignTokens.signatureAttention : IslandDesignTokens.signatureFailure)
        self.message = message()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: warning ? "exclamationmark.triangle" : "exclamationmark.circle")
                .accessibilityLabel(warning ? "Warning" : "Error")
            message.fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(color)
        .fixedSize(horizontal: false, vertical: true)
    }
}
