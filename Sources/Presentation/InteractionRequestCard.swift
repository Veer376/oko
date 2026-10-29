import SwiftUI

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
    @ViewBuilder private var permissionButtons: some View {
        Button("Not now") { permissionDecision(id, .notNow) }
        Button("This chat") { permissionDecision(id, .thisChat) }.help("Allow until Companion quits")
        Button("Always") { permissionDecision(id, .always) }.help("Save access for future chats")
    }
}
