import SwiftUI
import MVCIslandUI

/// Both surfaces bind directly to the same drafts; neither owns a second form.
struct InteractionRequestCard: View {
    @ObservedObject var store: InteractionRequestStore
    let id: UUID
    var inNotch = false
    let permissionDecision: (UUID, ResourcePermissionDecision) -> Void
    @State private var contentHeight: CGFloat = 1
    @FocusState private var editing: String?
    var beginEditing: () -> Void = {}
    var body: some View {
        if let prompt = store.pending.first(where: { $0.id == id }) {
            if inNotch {
                NotchInteractionRequestCard(store: store, prompt: prompt, permissionDecision: permissionDecision, beginEditing: beginEditing)
            } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(inNotch ? prompt.permission.map { "Allow access to \($0.title)?" } ?? prompt.title : prompt.title,
                          systemImage: prompt.permission == nil ? "questionmark.bubble" : "lock.shield")
                    Spacer()
                    if store.pending.count > 1 { Text("\(store.pending.count) pending").font(.caption) }
                }.font(inNotch ? .system(size: 14) : .headline)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let permission = prompt.permission {
                            if !inNotch { Text(permission.title) }
                            Text(permission.detail).font(.caption).textSelection(.enabled)
                            if let reason = permission.reason { Text(reason).font(.caption) }
                            DisclosureGroup("Access details") {
                                Text(permission.resourcesSummary).textSelection(.enabled)
                                if let command = permission.command { Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                            }.font(.caption)
                        }
                        ForEach(prompt.questions) { question in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(question.title).fixedSize(horizontal: false, vertical: true)
                                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                                    Button { store.update(id, question: question.id, answer: option) } label: {
                                        HStack(alignment: .top) {
                                            Image(systemName: prompt.answers[question.id] == option ? "largecircle.fill.circle" : "circle")
                                            VStack(alignment: .leading) {
                                                Text(option)
                                                if !question.descriptions[index].isEmpty { Text(question.descriptions[index]).font(.caption).opacity(0.7) }
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                                if question.allowsText {
                                    let binding = Binding(get: { store.pending.first(where: { $0.id == id })?.answers[question.id] ?? "" },
                                        set: { store.update(id, question: question.id, answer: $0) })
                                    Group {
                                        if question.secret { SecureField("Your answer", text: binding) }
                                        else { TextField("Your answer", text: binding) }
                                    }.textFieldStyle(.roundedBorder).focused($editing, equals: question.id).onTapGesture { beginEditing(); editing = question.id }
                                        .accessibilityLabel(question.title)
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { geometry in
                            Color.clear.onAppear { contentHeight = geometry.size.height }
                                .onChange(of: geometry.size.height) { _, height in contentHeight = height }
                        })
                }.frame(height: min(260, max(1, contentHeight))).scrollBounceBehavior(.basedOnSize)
                if prompt.permission != nil {
                    ViewThatFits {
                        HStack { permissionButtons }
                        VStack(alignment: .leading) { permissionButtons }
                    }
                } else {
                    HStack {
                        Button("Skip") { store.skipDisplayed(id) }
                        Spacer()
                        Button("Submit") { store.submit(id) }.disabled(!store.canSubmit(prompt))
                    }
                }
            }.padding(inNotch ? 0 : 12).background(.primary.opacity(inNotch ? 0 : 0.06), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .contain)
            }
        }
    }
    @ViewBuilder private var permissionButtons: some View {
        Button("Not now") { permissionDecision(id, .notNow) }
        Button("This chat") { permissionDecision(id, .thisChat) }.help("Allow until Companion quits")
        Button("Always") { permissionDecision(id, .always) }.help("Save access for future chats")
    }
}

/// The same request/draft owner as the panel, in the signature's narrow layout.
private struct NotchInteractionRequestCard: View {
    @ObservedObject var store: InteractionRequestStore
    let prompt: InteractionPrompt
    let permissionDecision: (UUID, ResourcePermissionDecision) -> Void
    let beginEditing: () -> Void
    @State private var details = false
    @State private var hint = ""
    @State private var typedQuestions: Set<String> = []
    @FocusState private var editing: String?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink: Color { Color(nsColor: IslandDesignTokens.signatureInk) }
    private var inlineAnswer: Bool { prompt.questions.count == 1 && prompt.questions[0].allowsText }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Capsule().fill(Color(nsColor: IslandDesignTokens.signatureAttention))
                    .frame(width: 4, height: 10).rotationEffect(.degrees(8)).accessibilityHidden(true)
                Text(prompt.permission.map { "Allow access to \($0.title)?" } ?? (prompt.questions.count == 1 ? prompt.questions[0].title : "Input needed"))
                    .font(SignatureTypography.font(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                if prompt.permission == nil && inlineAnswer { skipButton }
                if store.pending.count > 1 {
                    Text("\(store.pending.count) PENDING").font(SignatureTypography.font(size: 10.5, mono: true)).opacity(0.3)
                }
            }
            if let permission = prompt.permission {
                Text(permission.detail).foregroundStyle(ink.opacity(0.56)).textSelection(.enabled)
                if let reason = permission.reason { Text(reason).foregroundStyle(ink.opacity(0.3)).textSelection(.enabled) }
                Button { details.toggle() } label: {
                    HStack(spacing: 5) {
                        SignatureIcon(.chevron).scaleEffect(0.7).rotationEffect(.degrees(details ? 90 : 0))
                            .animation(reduced ? nil : SignatureMotion.arrive(0.3), value: details)
                        Text("Access details")
                    }.font(SignatureTypography.font(size: 12)).padding(.vertical, 3).padding(.trailing, 7)
                }.buttonStyle(SignatureButtonStyle()).accessibilityValue(details ? "Expanded" : "Collapsed")
                if details {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(permission.resourcesSummary)
                        if let command = permission.command { Text(command).font(SignatureTypography.font(size: 11.5, mono: true)) }
                    }.textSelection(.enabled).padding(10)
                        .background(ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                        .modifier(NotchRequestDetailEntrance())
                }
                HStack(spacing: 6) {
                    grant("Not now", decision: .notNow, treatment: .quiet, help: "Decline this request; no access is granted.")
                    Spacer(minLength: 0)
                    grant("Always", decision: .always, treatment: .secondary, help: "Save this access for future conversations.")
                    grant("This chat", decision: .thisChat, treatment: .solid, help: "Allow only this conversation, until Companion quits.")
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
                        }.buttonStyle(SignatureButtonStyle())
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
            if prompt.permission == nil && !inlineAnswer {
                HStack {
                    skipButton
                    Spacer()
                    submitButton
                }.padding(.top, 4)
            }
        }.font(SignatureTypography.font(size: 13)).foregroundStyle(ink)
            .padding(.top, 2).accessibilityElement(children: .contain)
    }
    private var skipButton: some View {
        Button { store.skipDisplayed(prompt.id) } label: {
            Text("Skip").font(SignatureTypography.font(size: 12)).padding(.horizontal, 8).frame(height: 28)
        }.buttonStyle(SignatureButtonStyle()).help("Skip this question").accessibilityLabel("Skip question")
    }
    private var submitButton: some View {
        Button { store.submit(prompt.id) } label: { SignatureIcon(.send).frame(width: 28, height: 28) }
            .buttonStyle(SignatureButtonStyle(.solid)).disabled(!store.canSubmit(prompt))
            .help("Submit answer").accessibilityLabel("Submit answer")
    }
    private func grant(_ title: String, decision: ResourcePermissionDecision, treatment: SignatureButtonStyle.Treatment, help: String) -> some View {
        Button { permissionDecision(prompt.id, decision) } label: {
            Text(title).font(SignatureTypography.font(size: 12.5, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
        }.buttonStyle(SignatureButtonStyle(treatment)).help(help)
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
