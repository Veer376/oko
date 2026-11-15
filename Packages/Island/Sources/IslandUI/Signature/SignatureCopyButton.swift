import SwiftUI

/// Explicit state is chosen by the owner; interaction feedback still belongs to the glyph.
public struct SignatureStateIcon: View {
    let name: SignatureIcon.Name
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(_ name: SignatureIcon.Name) { self.name = name }

    public var body: some View {
        ZStack { SignatureIcon(name).id(name).transition(.opacity) }
            .frame(width: 16, height: 16)
            .animation(reduced ? nil : SignatureMotion.arrive(0.22), value: name)
            .accessibilityHidden(true)
    }
}

/// Tokens prevent an older expiry from clearing a newer copy result.
struct SignatureCopyFeedback: Equatable {
    enum Result { case idle, copied, failed }
    private(set) var result = Result.idle
    private(set) var generation: UInt64 = 0
    var value: String {
        switch result {
        case .idle: ""
        case .copied: "Copied"
        case .failed: "Couldn’t copy. Try again."
        }
    }
    mutating func record(_ succeeded: Bool) {
        generation &+= 1
        result = succeeded ? .copied : .failed
    }
    mutating func reset() { generation &+= 1; result = .idle }
    mutating func expire(_ token: UInt64) {
        guard generation == token else { return }
        result = .idle
    }
}

/// The host owns the clipboard operation. Each mounted button owns only its result and deadline.
public struct SignatureCopyButton: View {
    let title: String
    let text: String
    let label: String?
    let size: CGFloat
    let ink: Color
    let onFocusChange: @MainActor (Bool) -> Void
    let copy: @MainActor () -> Bool
    @State private var feedback = SignatureCopyFeedback()
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

    public init(_ title: String, text: String, label: String? = nil, size: CGFloat = 28,
                ink: Color = Color(nsColor: IslandDesignTokens.signatureInk),
                onFocusChange: @escaping @MainActor (Bool) -> Void = { _ in },
                copy: @escaping @MainActor () -> Bool) {
        self.title = title; self.text = text; self.label = label; self.size = size; self.ink = ink; self.copy = copy
        self.onFocusChange = onFocusChange
    }

    public var body: some View {
        Button {
            feedback.record(copy())
        } label: {
            HStack(spacing: 5) {
                SignatureStateIcon(feedback.result == .copied ? .check : .copy)
                if let label {
                    ZStack {
                        Text(label).hidden()
                        Text("Copied").hidden()
                        Text(feedback.result == .copied ? "Copied" : label)
                    }
                }
            }
            .padding(.horizontal, label == nil ? 0 : 10)
            .frame(width: label == nil ? size : nil, height: size)
            .contentShape(RoundedRectangle(cornerRadius: label == nil ? 9 : size / 2))
        }
        .buttonStyle(SignatureButtonStyle(selected: label != nil,
            ink: feedback.result == .failed ? Color(nsColor: IslandDesignTokens.signatureFailure) : ink,
            focused: focused, cornerRadius: label == nil ? 9 : size / 2))
        .focused($focused)
        .focusEffectDisabled()
        .help(feedback.result == .idle ? title : feedback.value)
        .accessibilityLabel(title)
        .accessibilityValue(feedback.value)
        .task(id: feedback.generation) {
            guard feedback.result != .idle else { return }
            let token = feedback.generation
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            guard !Task.isCancelled else { return }
            feedback.expire(token)
        }
        .onChange(of: text) { _, _ in feedback.reset() }
        .onChange(of: enabled) { _, active in if !active { feedback.reset() } }
        .onChange(of: focused) { _, active in onFocusChange(active) }
        .onDisappear { feedback.reset(); onFocusChange(false) }
    }
}
