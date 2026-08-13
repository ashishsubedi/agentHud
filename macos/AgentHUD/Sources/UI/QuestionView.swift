import SwiftUI

struct QuestionView: View {
    let request: QuestionRequest
    var sessionDisplayName: String? = nil
    var projectPath: String? = nil
    var agent: String? = nil
    var isActivatable: Bool = false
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
        VStack(alignment: .leading, spacing: 8) {
            if let sessionDisplayName, !sessionDisplayName.isEmpty {
                let header = HStack(spacing: 6) {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 8, height: 8)
                    Text(sessionDisplayName)
                        .font(.caption.bold())
                    if let agent, !agent.isEmpty {
                        Text(agent)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06))
                            .cornerRadius(4)
                    }
                    if let projectPath, !projectPath.isEmpty {
                        Text(projectPath)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.bottom, 2)

                if let onActivate {
                    Button {
                        onActivate()
                    } label: {
                        header
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(sessionDisplayName) session")
                } else {
                    header
                }
            }

            HStack {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundColor(.blue)
                Text("Question")
                    .font(.headline)
                Spacer()
                Text("Awaiting Answer")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            ForEach(request.questions.indices, id: \.self) { index in
                let item = request.questions[index]
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.header.isEmpty ? item.question : "\(item.header) — \(item.question)")
                        .font(.subheadline.bold())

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
                    }

                    if item.custom {
                        TextField("Custom answer", text: Binding(
                            get: { customTexts[index] ?? "" },
                            set: { customTexts[index] = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }

            HStack(spacing: 12) {
                Button(role: .cancel) {
                    onResolve?(.reject, [])
                } label: {
                    Text("Dismiss")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    onResolve?(.answer, answers())
                } label: {
                    Text("Answer")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(12)
        .background(Color.blue.opacity(0.06))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.blue.opacity(0.2), lineWidth: 1)
        )
    }
}