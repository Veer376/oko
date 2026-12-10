import SwiftUI
import IslandUI

/// Both surfaces bind directly to the same drafts; neither owns a second form.
struct InteractionRequestCard: View {
    @ObservedObject var store: InteractionRequestStore
    let id: UUID
    var inNotch = false
    let permissionDecision: (UUID, ResourcePermissionDecision) -> Void
    var beginEditing: () -> Void = {}
    var body: some View {
        if let prompt = store.pending.first(where: { $0.id == id }) {
            SignatureRequestForm(store: store, prompt: prompt, inNotch: inNotch,
                permissionDecision: permissionDecision, beginEditing: beginEditing)
                .id(id)
        }
    }
}

/// One form and one draft owner; the panel adds a surface and keeps the
/// same decisions and keyboard actions as the notch.
private struct SignatureRequestForm: View {
    @ObservedObject var store: InteractionRequestStore
    let prompt: InteractionPrompt
    let inNotch: Bool
    let permissionDecision: (UUID, ResourcePermissionDecision) -> Void
    let beginEditing: () -> Void
    @State private var details = false
    @State private var hint = ""
    @State private var typedQuestions: Set<String> = []
    @FocusState private var editing: String?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink: Color { Color(nsColor: inNotch ? IslandDesignTokens.signatureInk : SidePanelTokens.ink) }
    private var ground: Color { inNotch ? .black : Color(nsColor: SidePanelTokens.canvas) }
    private var questionTitle: String { prompt.questions.count == 1 ? prompt.questions[0].title : "Input needed" }
    private var title: String { prompt.permission.map { $0.question ?? ($0.ask.isEmpty ? "Allow access to \($0.title)?" : $0.ask) } ?? questionTitle }
    private func control(_ treatment: SignatureButtonStyle.Treatment = .quiet) -> SignatureButtonStyle {
        SignatureButtonStyle(treatment, ink: ink, ground: ground)
    }
    private var inlineAnswer: Bool { prompt.questions.count == 1 && prompt.questions[0].allowsText }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Capsule().fill(Color(nsColor: IslandDesignTokens.signatureAttention))
                    .frame(width: 4, height: 10).rotationEffect(.degrees(8)).accessibilityHidden(true)
                Text(inNotch ? title : prompt.permission == nil ? "INPUT NEEDED" : prompt.permission?.question == nil ? "ACCESS REQUESTED" : "BEFORE OKO DOES THIS")
                    .font(inNotch ? SignatureTypography.font(size: 14, weight: .semibold) : SignatureTypography.font(size: 10.5, mono: true))
                    .foregroundStyle(ink.opacity(inNotch ? 1 : 0.64))
                Spacer(minLength: 0)
                if inNotch && prompt.permission == nil && inlineAnswer { skipButton }
                if store.pending.count > 1 {
                    Text("\(store.pending.count) PENDING").font(SignatureTypography.font(size: 10.5, mono: true)).opacity(0.3)
                }
            }
            if !inNotch {
                Text(title).font(SignatureTypography.font(size: 15, weight: .semibold)).textSelection(.enabled)
            }
            if let permission = prompt.permission {
                if !permission.detail.isEmpty { Text(permission.detail).foregroundStyle(ink.opacity(0.56)).textSelection(.enabled) }
                if let reason = permission.reason { Text(reason).foregroundStyle(ink.opacity(0.3)).textSelection(.enabled) }
                // A once request has nothing to expand but a website's address.
                if permission.durations == .chat || permission.address != nil {
                Button { details.toggle() } label: {
                    HStack(spacing: 5) {
                        SignatureIcon(.chevron).scaleEffect(0.7).rotationEffect(.degrees(details ? 90 : 0))
                            .animation(reduced ? nil : SignatureMotion.arrive(0.3), value: details)
                        Text(permission.address != nil ? "Show the address" : permission.question == nil ? "Access details" : "Show the command")
                    }.font(SignatureTypography.font(size: 12)).padding(.vertical, 3).padding(.trailing, 7)
                }.buttonStyle(control()).accessibilityValue(details ? "Expanded" : "Collapsed")
                }
                if details {
                    VStack(alignment: .leading, spacing: 6) {
                        if !permission.resourcesSummary.isEmpty { Text(permission.resourcesSummary) }
                        if let command = permission.command { Text(command).font(SignatureTypography.font(size: 11.5, mono: true)) }
                        if let address = permission.address { Text(address).font(SignatureTypography.font(size: 11.5, mono: true)) }
                    }.textSelection(.enabled).padding(10)
                        .background(ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                        .modifier(NotchRequestDetailEntrance())
                }
                HStack(spacing: 6) {
                    if permission.durations == .once {
                        grant("Not now", decision: .notNow, treatment: .quiet, help: "\(AppBrand.displayName) won’t do it, and will say what it couldn’t do.")
                        Spacer(minLength: 0)
                        grant("Always", decision: .always, treatment: .secondary, help: "It won’t ask again. Remove it any time in Settings, under Access.")
                        grant("Allow once", decision: .once, treatment: .solid, help: "Just this time. Nothing is saved.")
                    } else {
                    grant("Not now", decision: .notNow, treatment: .quiet, help: "Decline this request; no access is granted.")
                    Spacer(minLength: 0)
                    if permission.question != nil {
                        grant("Allow", decision: .thisChat, treatment: .solid, help: "Do it this once. Nothing is saved.")
                    } else {
                    grant("Always", decision: .always, treatment: .secondary, help: "Save this access for future conversations.")
                    grant("This chat", decision: .thisChat, treatment: .solid, help: "Allow only this conversation, until \(AppBrand.displayName) quits.")
                    }
                    }
                }.padding(.top, 4)
                Text(hint.isEmpty ? " " : hint).font(SignatureTypography.font(size: 11.5))
                    .foregroundStyle(ink.opacity(0.3)).frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(hint.isEmpty)
            }
            ForEach(prompt.questions) { question in
                VStack(alignment: .leading, spacing: 6) {
                    if prompt.questions.count > 1 { Text(question.title).font(SignatureTypography.font(size: 14, weight: .medium)).textSelection(.enabled) }
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        let selected = !typedQuestions.contains(question.id) && prompt.answers[question.id] == option
                        Button {
                            typedQuestions.remove(question.id); editing = nil
                            store.update(prompt.id, question: question.id, answer: option)
                        } label: {
                            HStack(spacing: 11) {
                                Capsule().fill(selected ? ink : .clear)
                                    .overlay(Capsule().stroke(ink.opacity(selected ? 1 : 0.3), lineWidth: 1.5))
                                    .frame(width: 7, height: 15).rotationEffect(.degrees(8))
                                    .scaleEffect(selected && !reduced ? 1.14 : 1)
                                    .animation(reduced ? nil : .spring(duration: 0.4, bounce: 0.22), value: selected)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option)
                                    if question.descriptions.indices.contains(index), !question.descriptions[index].isEmpty {
                                        Text(question.descriptions[index]).font(SignatureTypography.font(size: 12)).foregroundStyle(ink.opacity(0.3))
                                    }
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(control())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if question.allowsText {
                        let answer = Binding(get: {
                            let value = store.pending.first { $0.id == prompt.id }?.answers[question.id] ?? ""
                            return !typedQuestions.contains(question.id) && question.options.contains(value) ? "" : value
                        }, set: { typedQuestions.insert(question.id); store.update(prompt.id, question: question.id, answer: $0) })
                        HStack(spacing: 6) {
                            Group {
                                if question.secret { SecureField("Your answer", text: answer) }
                                else { TextField("Your answer", text: answer) }
                            }.textFieldStyle(.plain).focused($editing, equals: question.id)
                                .onTapGesture { beginEditing(); editing = question.id }
                                .onSubmit { if inlineAnswer && store.canSubmit(prompt) { store.submit(prompt.id) } }
                                .accessibilityLabel(question.title)
                            if inlineAnswer { submitButton }
                        }.padding(.leading, 12).padding(.trailing, 5).frame(height: 38)
                            .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            if prompt.permission == nil && (!inlineAnswer || !inNotch) {
                HStack {
                    skipButton
                    Spacer()
                    if !inlineAnswer { submitButton }
                }.padding(.top, 4)
            }
        }.font(SignatureTypography.font(size: 13)).foregroundStyle(ink)
            .padding(.horizontal, inNotch ? 0 : 14)
            .padding(.vertical, inNotch ? 2 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ink.opacity(inNotch ? 0 : 0.045), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
    }
    private var skipButton: some View {
        Button { store.skipDisplayed(prompt.id) } label: {
            Text("Skip").font(SignatureTypography.font(size: 12)).padding(.horizontal, 8).frame(height: 28)
        }.buttonStyle(control()).help("Skip this question").accessibilityLabel("Skip question")
    }
    private var submitButton: some View {
        Button { store.submit(prompt.id) } label: { SignatureIcon(.send).frame(width: 28, height: 28) }
            .buttonStyle(control(.solid)).disabled(!store.canSubmit(prompt))
            .help("Submit answer").accessibilityLabel("Submit answer")
    }
    private func grant(_ title: String, decision: ResourcePermissionDecision, treatment: SignatureButtonStyle.Treatment, help: String) -> some View {
        Button { permissionDecision(prompt.id, decision) } label: {
            Text(title).font(SignatureTypography.font(size: 12.5, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
        }.buttonStyle(control(treatment)).help(help)
            .onHover { hint = $0 ? help : "" }
    }
}

/// Animate ink after layout has its final height. Shell growth has one target,
/// rather than following every intermediate measurement of the disclosure.
private struct NotchRequestDetailEntrance: ViewModifier {
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content.opacity(appeared || reduced ? 1 : 0).offset(y: appeared || reduced ? 0 : 6)
            .onAppear { withAnimation(reduced ? nil : SignatureMotion.arrive(0.3)) { appeared = true } }
    }
}
