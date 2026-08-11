import Foundation

public enum QuestionState: String, Codable, Sendable, Equatable {
    case pending
    case answered
    case rejected
    case expired
    case cancelled
}

public enum QuestionDecision: String, Codable, Sendable {
    case answer
    case reject
}

public struct QuestionOption: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { label }
    public let label: String
    public let description: String

    public init(label: String, description: String = "") {
        self.label = label
        self.description = description
    }
}

public struct QuestionItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { header + question }
    public let question: String
    public let header: String
    public let options: [QuestionOption]
    public let multiple: Bool
    public let custom: Bool

    public init(
        question: String,
        header: String,
        options: [QuestionOption] = [],
        multiple: Bool = false,
        custom: Bool = false
    ) {
        self.question = question
        self.header = header
        self.options = options
        self.multiple = multiple
        self.custom = custom
    }

    enum CodingKeys: String, CodingKey {
        case question, header, options, multiple, custom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = try c.decode(String.self, forKey: .question)
        header = try c.decode(String.self, forKey: .header)
        options = try c.decodeIfPresent([QuestionOption].self, forKey: .options) ?? []
        multiple = try c.decodeIfPresent(Bool.self, forKey: .multiple) ?? false
        custom = try c.decodeIfPresent(Bool.self, forKey: .custom) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(question, forKey: .question)
        try c.encode(header, forKey: .header)
        try c.encode(options, forKey: .options)
        try c.encode(multiple, forKey: .multiple)
        try c.encode(custom, forKey: .custom)
    }
}

public struct QuestionRequest: Identifiable, Sendable, Equatable {
    public var id: String { questionId }
    public let questionId: String
    public let sessionId: String
    public let tool: String?
    public let questions: [QuestionItem]
    public var state: QuestionState
    public let timestamp: Date
    public let connectionID: Int

    public init(
        questionId: String,
        sessionId: String,
        tool: String? = nil,
        questions: [QuestionItem],
        state: QuestionState = .pending,
        timestamp: Date = Date(),
        connectionID: Int
    ) {
        self.questionId = questionId
        self.sessionId = sessionId
        self.tool = tool
        self.questions = questions
        self.state = state
        self.timestamp = timestamp
        self.connectionID = connectionID
    }
}