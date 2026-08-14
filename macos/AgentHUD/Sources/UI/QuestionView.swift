import SwiftUI

struct QuestionView: View {
    let request: QuestionRequest
    var sessionDisplayName: String? = nil
    var projectPath: String? = nil
    var agent: String? = nil
    var isActivatable: Bool = false
    var scale: CGFloat = 1.0
    var onActivate: (() -> Void)? = nil
    var onResolve: ((QuestionDecision, [[String]]) -> Void)?

    @State private var singleSelection: [Int: String] = [:]
    @State private var multiSelection: [Int: Set<String>] = [:]
    @State private var customTexts: [Int: String] = [:]
    @State private var isHeaderHovered: Bool = false

    private func answers() -> [[String]] {
        request.questions.indices.map { index in
            let item = request.questions[index]
            var selected: [String] = []
            if item.multiple {
                selected = item.options.filter { multiSelection[index]?.contains($0.label) == true }.map(\.label)
            } else if let label = singleSelection[index] {
                selected = [label]
            }
            if item.custom, let text = customTexts[index], !text.isEmpty {
                selected.append(text)
            }
            return selected
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            headerAndPromptView
            questionItemsView
            actionButtonsRow
        }
        .padding(12 * scale)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
        .cornerRadius(10 * scale)
        .overlay(
            RoundedRectangle(cornerRadius: 10 * scale)
                .stroke(isHeaderHovered && onActivate != nil ? Color.accentColor.opacity(0.3) : Color.blue.opacity(0.2), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var headerAndPromptView: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            if let sessionDisplayName, !sessionDisplayName.isEmpty {
                HStack(spacing: 6 * scale) {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 8 * scale, height: 8 * scale)
                    Text(sessionDisplayName)
                        .font(.system(size: 11 * scale, weight: .bold))
                        .foregroundColor(.primary)
                    if let agent, !agent.isEmpty {
                        Text(agent)
                            .font(.system(size: 9.5 * scale, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 5 * scale)
                            .padding(.vertical, 1.5 * scale)
                            .background(Color.primary.opacity(0.06))
                            .cornerRadius(4 * scale)
                    }
                    if let projectPath, !projectPath.isEmpty {
                        Text(projectPath)
                            .font(.system(size: 9.5 * scale))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if onActivate != nil {
                        HStack(spacing: 3 * scale) {
                            Text("Jump to terminal")
                                .font(.system(size: 9 * scale, weight: .medium))
                                .opacity(isHeaderHovered ? 1.0 : 0.0)
                            Image(systemName: isHeaderHovered ? "arrow.up.forward.app.fill" : "arrow.up.forward.app")
                                .font(.system(size: 10.5 * scale, weight: .semibold))
                        }
                        .foregroundColor(isHeaderHovered ? .accentColor : .secondary.opacity(0.6))
                        .scaleEffect(isHeaderHovered ? 1.08 : 1.0)
                    }
                }
                .padding(.bottom, 2)
            }

            HStack(spacing: 6 * scale) {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundColor(.blue)
                    .font(.system(size: 13 * scale, weight: .semibold))
                Text("Clarification Prompt")
                    .font(.system(size: 13 * scale, weight: .bold))
                    .foregroundColor(.primary)
                Spacer()
                Text("Awaiting Response")
                    .font(.system(size: 11 * scale))
                    .foregroundColor(.secondary)
            }
        }
        .padding(6 * scale)
        .background(
            RoundedRectangle(cornerRadius: 8 * scale)
                .fill(isHeaderHovered && onActivate != nil ? Color.white.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onActivate?()
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHeaderHovered = hovering
            }
            if onActivate != nil {
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
        }
        .help(onActivate != nil ? "Click to jump to this session in terminal" : "")
    }

    @ViewBuilder
    private var questionItemsView: some View {
        ForEach(request.questions.indices, id: \.self) { index in
            let item = request.questions[index]
            questionItemRow(index: index, item: item)
        }
    }

    @ViewBuilder
    private func questionItemRow(index: Int, item: QuestionItem) -> some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            Text(item.header.isEmpty ? item.question : "\(item.header) — \(item.question)")
                .font(.system(size: 12 * scale, weight: .semibold))

            if item.multiple {
                ForEach(item.options) { option in
                    Toggle(option.label, isOn: Binding(
                        get: { multiSelection[index]?.contains(option.label) ?? false },
                        set: { isOn in
                            if isOn {
                                var selected = multiSelection[index] ?? []
                                selected.insert(option.label)
                                multiSelection[index] = selected
                            } else {
                                multiSelection[index]?.remove(option.label)
                            }
                        }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5 * scale))
                }
            } else if !item.options.isEmpty {
                Picker("", selection: Binding(
                    get: { singleSelection[index] ?? "" },
                    set: { singleSelection[index] = $0 }
                )) {
                    ForEach(item.options) { option in
                        Text(option.label).tag(option.label)
                    }
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .font(.system(size: 11.5 * scale))
            }

            if item.custom {
                TextField("Custom answer", text: Binding(
                    get: { customTexts[index] ?? "" },
                    set: { customTexts[index] = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5 * scale))
            }
        }
    }

    @ViewBuilder
    private var actionButtonsRow: some View {
        HStack(spacing: 8 * scale) {
            Button {
                onResolve?(.answer, answers())
            } label: {
                Text("Answer")
                    .font(.system(size: 12 * scale, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button(role: .cancel) {
                onResolve?(.reject, [])
            } label: {
                Text("Dismiss")
                    .font(.system(size: 12 * scale, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding(.top, 4 * scale)
    }
}