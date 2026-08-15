import Foundation

enum IPCMessageType: String, Codable, CaseIterable, Sendable {
    case hello
    case helloAck = "hello.ack"
    case sessionStarted = "session.started"
    case sessionUpdated = "session.updated"
    case sessionEnded = "session.ended"
    case permissionRequested = "permission.requested"
    case permissionResolve = "permission.resolve"
    case questionRequested = "question.requested"
    case questionResolve = "question.resolve"
    case ack

    /// Message types that must carry a sessionId (plan §14-16, §60.3).
    var requiresSessionId: Bool {
        switch self {
        case .sessionStarted, .sessionUpdated, .sessionEnded,
             .permissionRequested, .permissionResolve,
             .questionRequested, .questionResolve: true
        case .hello, .helloAck, .ack: false
        }
    }
}

enum PermissionDecision: String, Codable, Sendable {
    case approve
    case always
    case deny
}

struct HelloPayload: Codable, Equatable, Sendable {
    var clientId: String
    var pid: Int
    var agentVersion: String
}

struct HelloAckPayload: Codable, Equatable, Sendable {
    var serverVersion: String
}

struct AckPayload: Codable, Equatable, Sendable {
    var messageId: String
    var success: Bool
    var error: String?
}

struct SessionStartedPayload: Codable, Equatable, Sendable {
    var projectPath: String?
    var displayName: String
    var branch: String?
    var activationContext: SessionActivationContext?
}

struct SessionUpdatedPayload: Codable, Equatable, Sendable {
    var status: String
    var currentTool: String?
    var detail: String?
}

struct SessionEndedPayload: Codable, Equatable, Sendable {}

struct PermissionRequestedPayload: Codable, Equatable, Sendable {
    var permissionId: String
    var tool: String
    var description: String?
    var command: String?
    var workingDirectory: String?
}

struct PermissionResolvePayload: Codable, Equatable, Sendable {
    var permissionId: String
    var decision: PermissionDecision
}

struct QuestionRequestedPayload: Codable, Equatable, Sendable {
    var questionId: String
    var tool: String?
    var questions: [QuestionItem]
}

struct QuestionResolvePayload: Codable, Equatable, Sendable {
    var questionId: String
    var decision: QuestionDecision
    var answers: [[String]] = []
}

enum IPCMessageError: Swift.Error, Equatable, Sendable {
    case unknownType(String)
    case unsupportedVersion(Int)
    case missingField(String)
    case malformedTimestamp
    case invalidPayload(String)
}

struct IPCMessage: Codable, Equatable, Sendable {
    enum Payload: Equatable, Sendable {
        case hello(HelloPayload)
        case helloAck(HelloAckPayload)
        case sessionStarted(SessionStartedPayload)
        case sessionUpdated(SessionUpdatedPayload)
        case sessionEnded(SessionEndedPayload)
        case permissionRequested(PermissionRequestedPayload)
        case permissionResolve(PermissionResolvePayload)
        case questionRequested(QuestionRequestedPayload)
        case questionResolve(QuestionResolvePayload)
        case ack(AckPayload)

        static var sessionEnded: Payload {
            .sessionEnded(SessionEndedPayload())
        }
    }

    var version: Int
    var id: String
    var timestamp: Date
    var agent: String
    var sessionId: String?
    var type: IPCMessageType
    var payload: Payload

    enum CodingKeys: String, CodingKey {
        case version, id, type, timestamp, agent, sessionId, payload
    }

    static func encode(_ message: IPCMessage) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(message)
    }

    static func decode(_ data: Data) throws -> IPCMessage {
        let decoder = JSONDecoder()
        return try decoder.decode(IPCMessage.self, from: data)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(id, forKey: .id)
        try container.encode(type.rawValue, forKey: .type)
        let iso8601 = ISO8601DateFormatter()
        try container.encode(iso8601.string(from: timestamp), forKey: .timestamp)
        try container.encode(agent, forKey: .agent)
        try container.encodeIfPresent(sessionId, forKey: .sessionId)
        switch payload {
        case .hello(let p): try container.encode(p, forKey: .payload)
        case .helloAck(let p): try container.encode(p, forKey: .payload)
        case .sessionStarted(let p): try container.encode(p, forKey: .payload)
        case .sessionUpdated(let p): try container.encode(p, forKey: .payload)
        case .sessionEnded(let p): try container.encode(p, forKey: .payload)
        case .permissionRequested(let p): try container.encode(p, forKey: .payload)
        case .permissionResolve(let p): try container.encode(p, forKey: .payload)
        case .questionRequested(let p): try container.encode(p, forKey: .payload)
        case .questionResolve(let p): try container.encode(p, forKey: .payload)
        case .ack(let p): try container.encode(p, forKey: .payload)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        func stringField(_ key: CodingKeys, _ name: String) throws -> String {
            do { return try container.decode(String.self, forKey: key) }
            catch DecodingError.keyNotFound { throw IPCMessageError.missingField(name) }
            catch { throw IPCMessageError.invalidPayload(name) }
        }

        let rawType = try stringField(.type, "type")
        guard let decodedType = IPCMessageType(rawValue: rawType) else {
            throw IPCMessageError.unknownType(rawType)
        }
        type = decodedType

        do { version = try container.decode(Int.self, forKey: .version) }
        catch DecodingError.keyNotFound { throw IPCMessageError.missingField("version") }
        catch { throw IPCMessageError.invalidPayload("version") }
        guard version == 1 else { throw IPCMessageError.unsupportedVersion(version) }

        id = try stringField(.id, "id")
        agent = try stringField(.agent, "agent")

        guard container.contains(.timestamp) else {
            throw IPCMessageError.missingField("timestamp")
        }
        let rawTimestamp: String
        do {
            rawTimestamp = try container.decode(String.self, forKey: .timestamp)
        } catch {
            throw IPCMessageError.malformedTimestamp
        }
        let iso8601 = ISO8601DateFormatter()
        let iso8601Ms = ISO8601DateFormatter()
        iso8601Ms.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let parsed = iso8601.date(from: rawTimestamp) ?? iso8601Ms.date(from: rawTimestamp) else {
            throw IPCMessageError.malformedTimestamp
        }
        timestamp = parsed

        sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
        if type.requiresSessionId && sessionId == nil {
            throw IPCMessageError.missingField("sessionId")
        }

        guard container.contains(.payload) else { throw IPCMessageError.missingField("payload") }

        do {
            switch type {
            case .hello:
                payload = .hello(try container.decode(HelloPayload.self, forKey: .payload))
            case .helloAck:
                payload = .helloAck(try container.decode(HelloAckPayload.self, forKey: .payload))
            case .sessionStarted:
                payload = .sessionStarted(try container.decode(SessionStartedPayload.self, forKey: .payload))
            case .sessionUpdated:
                payload = .sessionUpdated(try container.decode(SessionUpdatedPayload.self, forKey: .payload))
            case .sessionEnded:
                payload = .sessionEnded(try container.decode(SessionEndedPayload.self, forKey: .payload))
            case .permissionRequested:
                payload = .permissionRequested(try container.decode(PermissionRequestedPayload.self, forKey: .payload))
            case .permissionResolve:
                let p = try container.decode(PermissionResolvePayload.self, forKey: .payload)
                guard p.decision == .approve || p.decision == .always || p.decision == .deny else {
                    throw IPCMessageError.invalidPayload("decision")
                }
                payload = .permissionResolve(p)
            case .questionRequested:
                payload = .questionRequested(try container.decode(QuestionRequestedPayload.self, forKey: .payload))
            case .questionResolve:
                let p = try container.decode(QuestionResolvePayload.self, forKey: .payload)
                guard p.decision == .answer || p.decision == .reject else {
                    throw IPCMessageError.invalidPayload("decision")
                }
                payload = .questionResolve(p)
            case .ack:
                payload = .ack(try container.decode(AckPayload.self, forKey: .payload))
            }
        } catch let DecodingError.keyNotFound(key, _) {
            throw IPCMessageError.missingField(key.stringValue)
        } catch let DecodingError.dataCorrupted(context) {
            throw IPCMessageError.invalidPayload(context.codingPath.last?.stringValue ?? "payload")
        } catch let error as IPCMessageError {
            throw error
        } catch {
            throw IPCMessageError.invalidPayload("payload")
        }
    }

    init(version: Int, id: String, timestamp: Date, agent: String,
         sessionId: String?, type: IPCMessageType, payload: Payload) {
        self.version = version
        self.id = id
        self.timestamp = timestamp
        self.agent = agent
        self.sessionId = sessionId
        self.type = type
        self.payload = payload
    }
}