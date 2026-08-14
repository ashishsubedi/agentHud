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
            // Interactive Header & Prompt Title (Clicking navigates to session)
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
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10 * scale))
                                .foregroundColor(.secondary.opacity(0.7))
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
            .contentShape(Rectangle())
            .onTapGesture {
                onActivate?()
            }
            .onHover { hovering in
                if onActivate != nil {
                    if hovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            }

            // Question Items and Inputs
            ForEach(request.questions.indices, id: \.self) { index in
                let item = request.questions[index]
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

            // Action Buttons Row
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
        .padding(12 * scale)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
        .cornerRadius(10 * scale)
        .overlay(
            RoundedRectangle(cornerRadius: 10 * scale)
                .stroke(Color.blue.opacity(0.2), lineWidth: 0.75)
        )
    }
}