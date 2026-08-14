import Foundation
import Testing
@testable import AgentHUD

struct ProtocolTests {
    private static func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).json")
        return try Data(contentsOf: url)
    }

    private static func mutatedJSON(_ data: Data, set key: String, to value: Any) throws -> Data {
        var dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        dict[key] = value
        return try JSONSerialization.data(withJSONObject: dict)
    }

    private static func mutatedJSON(_ data: Data, remove key: String) throws -> Data {
        var dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        dict.removeValue(forKey: key)
        return try JSONSerialization.data(withJSONObject: dict)
    }

    private static func makeMessage(type: IPCMessageType, sessionId: String? = nil) -> IPCMessage {
        let payload: IPCMessage.Payload
        switch type {
        case .hello:
            payload = .hello(HelloPayload(clientId: "client-1", pid: 1234, agentVersion: "1.0.0"))
        case .helloAck:
            payload = .helloAck(HelloAckPayload(serverVersion: "0.1.0"))
        case .sessionStarted:
            payload = .sessionStarted(SessionStartedPayload(projectPath: "/tmp/proj", displayName: "proj"))
        case .sessionUpdated:
            payload = .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "bash"))
        case .sessionEnded:
            payload = .sessionEnded(SessionEndedPayload())
        case .permissionRequested:
            payload = .permissionRequested(PermissionRequestedPayload(
                permissionId: "per_1", tool: "bash", description: nil, command: "ls", workingDirectory: "/tmp"))
        case .permissionResolve:
            payload = .permissionResolve(PermissionResolvePayload(permissionId: "per_1", decision: .approve))
        case .questionRequested:
            payload = .questionRequested(QuestionRequestedPayload(
                questionId: "que_1",
                tool: "question",
                questions: [
                    QuestionItem(question: "Which framework?", header: "Framework",
                                 options: [QuestionOption(label: "SwiftUI", description: "native"),
                                           QuestionOption(label: "AppKit", description: "native")],
                                 multiple: false, custom: true)
                ]))
        case .questionResolve:
            payload = .questionResolve(QuestionResolvePayload(
                questionId: "que_1", decision: .answer, answers: [["SwiftUI"]]))
        case .ack:
            payload = .ack(AckPayload(messageId: "msg-1", success: true, error: nil))
        }
        return IPCMessage(
            version: 1,
            id: "envelope-id",
            timestamp: Date(timeIntervalSince1970: 1_728_000_000),
            agent: "test-agent",
            sessionId: sessionId,
            type: type,
            payload: payload)
    }

    @Test func roundTripsEveryMessageType() throws {
        for type in IPCMessageType.allCases {
            let original = Self.makeMessage(type: type, sessionId: type.requiresSessionId ? "ses_1" : nil)
            let decoded = try IPCMessage.decode(IPCMessage.encode(original))
            #expect(decoded == original)
            #expect(decoded.id == original.id)
            #expect(decoded.timestamp == original.timestamp)
        }
    }

    @Test func roundTripPermissionResolveDeny() throws {
        let message = IPCMessage(
            version: 1, id: "d1", timestamp: Date(timeIntervalSince1970: 1_728_000_001),
            agent: "a", sessionId: "ses_1", type: .permissionResolve,
            payload: .permissionResolve(PermissionResolvePayload(permissionId: "per_2", decision: .deny)))
        let decoded = try IPCMessage.decode(IPCMessage.encode(message))
        #expect(decoded == message)
    }

    @Test func roundTripPermissionResolveAlways() throws {
        let message = IPCMessage(
            version: 1, id: "d2", timestamp: Date(timeIntervalSince1970: 1_728_000_001),
            agent: "a", sessionId: "ses_1", type: .permissionResolve,
            payload: .permissionResolve(PermissionResolvePayload(permissionId: "per_3", decision: .always)))
        let decoded = try IPCMessage.decode(IPCMessage.encode(message))
        #expect(decoded == message)
    }

    @Test func fixtureDecodesEveryMessageType() throws {
        let cases: [(String, IPCMessageType)] = [
            ("hello", .hello),
            ("hello.ack", .helloAck),
            ("session.started", .sessionStarted),
            ("session.updated", .sessionUpdated),
            ("session.ended", .sessionEnded),
            ("permission.requested", .permissionRequested),
            ("permission.resolve", .permissionResolve),
            ("ack", .ack),
        ]
        for (name, type) in cases {
            let message = try IPCMessage.decode(try Self.fixture(name))
            #expect(message.type == type)
            #expect(message.version == 1)
            #expect(!message.id.isEmpty)
            #expect(!message.agent.isEmpty)
        }
    }

    @Test func fixtureHelloPayloadFields() throws {
        let message = try IPCMessage.decode(try Self.fixture("hello"))
        guard case .hello(let payload) = message.payload else {
            Issue.record("expected hello payload"); return
        }
        #expect(payload.clientId == "9c8b7a65-4d3e-4f2a-b1c0-1234567890ab")
        #expect(payload.pid == 4242)
        #expect(payload.agentVersion == "1.18.16")
    }

    @Test func fixtureSessionStartedPayloadFields() throws {
        let message = try IPCMessage.decode(try Self.fixture("session.started"))
        guard case .sessionStarted(let payload) = message.payload else {
            Issue.record("expected session.started payload"); return
        }
        #expect(payload.displayName == "my-project")
        #expect(payload.branch == "feature/notifications")
        #expect(payload.activationContext == nil)
    }

    @Test func fixtureSessionStartedActivationContextFields() throws {
        let message = try IPCMessage.decode(try Self.fixture("session.started.activation"))
        guard case .sessionStarted(let payload) = message.payload else {
            Issue.record("expected session.started payload"); return
        }
        #expect(payload.activationContext?.application == "Ghostty")
        #expect(payload.activationContext?.pid == 12345)
    }

    @Test func fixturePermissionRequestedPayloadFields() throws {
        let message = try IPCMessage.decode(try Self.fixture("permission.requested"))
        guard case .permissionRequested(let payload) = message.payload else {
            Issue.record("expected permission.requested payload"); return
        }
        #expect(payload.permissionId == "per_123456")
        #expect(payload.command == "rm -rf node_modules")
        #expect(message.sessionId == "ses_abc123")
    }

    @Test func fixtureDecodesQuestionTypes() throws {
        let cases: [(String, IPCMessageType)] = [
            ("question.requested", .questionRequested),
            ("question.resolve", .questionResolve),
        ]
        for (name, type) in cases {
            let message = try IPCMessage.decode(try Self.fixture(name))
            #expect(message.type == type)
            #expect(message.sessionId == "ses_abc123")
        }
    }

    @Test func fixtureQuestionRequestedPayloadFields() throws {
        let message = try IPCMessage.decode(try Self.fixture("question.requested"))
        guard case .questionRequested(let payload) = message.payload else {
            Issue.record("expected question.requested payload"); return
        }
        #expect(payload.questionId == "que_654321")
        #expect(payload.tool == "question")
        #expect(payload.questions.count == 1)
        let item = payload.questions[0]
        #expect(item.header == "Framework")
        #expect(item.question == "Which framework should I use?")
        #expect(item.options.map(\.label) == ["SwiftUI", "AppKit"])
        #expect(item.options[0].description == "Native declarative macOS UI")
        #expect(item.multiple == false)
        #expect(item.custom == true)
    }

    @Test func fixtureQuestionResolvePayloadFields() throws {
        let message = try IPCMessage.decode(try Self.fixture("question.resolve"))
        guard case .questionResolve(let payload) = message.payload else {
            Issue.record("expected question.resolve payload"); return
        }
        #expect(payload.questionId == "que_654321")
        #expect(payload.decision == .answer)
        #expect(payload.answers == [["SwiftUI"]])
    }

    @Test func questionItemMissingOptionalFieldsDefault() throws {
        let json = #"{"question":"Go?","header":"Next","options":[]}"#
        let item = try JSONDecoder().decode(QuestionItem.self, from: Data(json.utf8))
        #expect(item.question == "Go?")
        #expect(item.multiple == false)
        #expect(item.custom == false)
        #expect(item.options.isEmpty)
    }

    @Test func questionRequestedMissingQuestionIdRejected() throws {
        let data = try Self.mutatedJSON(
            Self.fixture("question.requested"),
            set: "payload",
            to: ["tool": "question", "questions": [["question": "Go?", "header": "Next", "options": []]]])
        #expect(throws: IPCMessageError.missingField("questionId")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func invalidQuestionDecisionRejected() throws {
        let data = try Self.mutatedJSON(
            Self.fixture("question.resolve"),
            set: "payload",
            to: ["questionId": "que_1", "decision": "maybe", "answers": []])
        #expect(throws: IPCMessageError.invalidPayload("decision")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func questionResolveWithoutSessionIdRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("question.resolve"), remove: "sessionId")
        #expect(throws: IPCMessageError.missingField("sessionId")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func unknownTypeRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("hello"), set: "type", to: "bogus.event")
        #expect(throws: IPCMessageError.unknownType("bogus.event")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func unsupportedVersionRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("hello"), set: "version", to: 2)
        #expect(throws: IPCMessageError.unsupportedVersion(2)) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func missingEnvelopeFieldRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("hello"), remove: "id")
        #expect(throws: IPCMessageError.missingField("id")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func sessionMessageWithoutSessionIdRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("session.started"), remove: "sessionId")
        #expect(throws: IPCMessageError.missingField("sessionId")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func extraUnknownFieldsTolerated() throws {
        let data = try Self.mutatedJSON(Self.fixture("session.updated"), set: "x-extra", to: ["nested": [1, 2, 3]])
        let message = try IPCMessage.decode(data)
        #expect(message.type == .sessionUpdated)
    }

    @Test func parsesIso8601WithFractionalSeconds() throws {
        let json = #"{"version":1,"id":"msg-1","type":"hello","timestamp":"2026-08-10T23:48:09.123Z","agent":"opencode","payload":{"clientId":"c1","pid":100,"agentVersion":"1.0"}}"#
        let message = try IPCMessage.decode(Data(json.utf8))
        #expect(message.type == .hello)
        #expect(message.timestamp.timeIntervalSince1970 > 0)
    }

    @Test func malformedTimestampRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("hello"), set: "timestamp", to: "2026-02-30T25:61:00Z")
        #expect(throws: IPCMessageError.malformedTimestamp) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func invalidDecisionRejected() throws {
        let data = try Self.mutatedJSON(
            Self.fixture("permission.resolve"),
            set: "payload",
            to: ["permissionId": "per_123456", "decision": "maybe"])
        #expect(throws: IPCMessageError.invalidPayload("decision")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func missingPayloadRejected() throws {
        let data = try Self.mutatedJSON(Self.fixture("session.ended"), remove: "payload")
        #expect(throws: IPCMessageError.missingField("payload")) {
            _ = try IPCMessage.decode(data)
        }
    }

    @Test func sessionStartedWithTerminalTargetRoundTrips() throws {
        let target = TerminalTarget(
            kind: .tmux,
            paneId: "%3",
            socketPath: "/tmp/tmux-501/default"
        )
        let context = SessionActivationContext(
            application: "Ghostty",
            pid: 12345,
            terminalTarget: target
        )
        let message = IPCMessage(
            version: 1,
            id: "msg-nav-1",
            timestamp: Date(timeIntervalSince1970: 1_728_000_000),
            agent: "opencode",
            sessionId: "ses_123",
            type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(
                projectPath: "/tmp/proj",
                displayName: "proj",
                activationContext: context
            ))
        )
        let encoded = try IPCMessage.encode(message)
        let decoded = try IPCMessage.decode(encoded)
        #expect(decoded == message)

        guard case .sessionStarted(let payload) = decoded.payload else {
            Issue.record("expected sessionStarted payload")
            return
        }
        #expect(payload.activationContext?.terminalTarget?.kind == .tmux)
        #expect(payload.activationContext?.terminalTarget?.paneId == "%3")
        #expect(payload.activationContext?.terminalTarget?.socketPath == "/tmp/tmux-501/default")
    }

    @Test func sessionStartedDecodesAllTerminalTargetKinds() throws {
        let jsonHerdr = """
        {
          "version": 1,
          "id": "m1",
          "timestamp": "2026-08-14T00:00:00Z",
          "agent": "agy",
          "sessionId": "ses_h",
          "type": "session.started",
          "payload": {
            "displayName": "backend",
            "activationContext": {
              "application": "Ghostty",
              "pid": 111,
              "terminalTarget": {
                "kind": "herdr",
                "paneId": "pane_abc",
                "tabId": "tab_1",
                "workspaceId": "ws_1",
                "socketPath": "/tmp/herdr.sock"
              }
            }
          }
        }
        """
        let msgHerdr = try IPCMessage.decode(Data(jsonHerdr.utf8))
        guard case .sessionStarted(let pHerdr) = msgHerdr.payload else {
            Issue.record("expected session.started")
            return
        }
        #expect(pHerdr.activationContext?.terminalTarget?.kind == .herdr)
        #expect(pHerdr.activationContext?.terminalTarget?.paneId == "pane_abc")
        #expect(pHerdr.activationContext?.terminalTarget?.tabId == "tab_1")

        let jsonGhostty = """
        {
          "version": 1,
          "id": "m2",
          "timestamp": "2026-08-14T00:00:00Z",
          "agent": "opencode",
          "sessionId": "ses_g",
          "type": "session.started",
          "payload": {
            "displayName": "frontend",
            "activationContext": {
              "application": "Ghostty",
              "pid": 222,
              "terminalTarget": {
                "kind": "ghostty",
                "tty": "/dev/ttys005",
                "processPid": 333
              }
            }
          }
        }
        """
        let msgGhostty = try IPCMessage.decode(Data(jsonGhostty.utf8))
        guard case .sessionStarted(let pGhostty) = msgGhostty.payload else {
            Issue.record("expected session.started")
            return
        }
        #expect(pGhostty.activationContext?.terminalTarget?.kind == .ghostty)
        #expect(pGhostty.activationContext?.terminalTarget?.tty == "/dev/ttys005")
        #expect(pGhostty.activationContext?.terminalTarget?.processPid == 333)
    }

    @Test func navigationCapabilityReflectsContext() {
        let sessionNone = AgentSession(
            sessionId: "s0",
            agent: "opencode",
            displayName: "s0",
            projectPath: "/tmp"
        )
        #expect(sessionNone.navigationCapability == .none)

        let sessionHostOnly = AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "s1",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(application: "Ghostty", pid: 123)
        )
        #expect(sessionHostOnly.navigationCapability == .hostAppOnly)

        let sessionTmux = AgentSession(
            sessionId: "s2",
            agent: "opencode",
            displayName: "s2",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 123,
                terminalTarget: TerminalTarget(kind: .tmux, paneId: "%1")
            )
        )
        #expect(sessionTmux.navigationCapability == .exactTarget(.tmux))

        let sessionHerdr = AgentSession(
            sessionId: "s3",
            agent: "agy",
            displayName: "s3",
            projectPath: "/tmp",
            activationContext: SessionActivationContext(
                application: "Ghostty",
                pid: 123,
                terminalTarget: TerminalTarget(kind: .herdr, paneId: "p1")
            )
        )
        #expect(sessionHerdr.navigationCapability == .exactTarget(.herdr))
    }
}