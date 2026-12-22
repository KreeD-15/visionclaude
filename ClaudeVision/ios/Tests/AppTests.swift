import Network
import XCTest
@testable import KozoynakAI

final class AudioHealthTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    /// Eski xato: mikrofon har soniyada qayta ochilardi.
    func testHealthyMicIsNeverRestarted() {
        var health = AudioHealth()
        for tick in 1...240 {
            let now = start.addingTimeInterval(Double(tick) * 0.5)
            let action = health.check(
                now: now, engineRunning: true, lastAction: start,
                lastBuffer: now.addingTimeInterval(-0.1), glassesMic: true)
            XCTAssertEqual(action, .healthy)
        }
    }

    func testDeadMicEscalatesSlowlyAndFallsBackToPhone() {
        var health = AudioHealth()
        var last = start
        var actions: [AudioHealth.Action] = []
        for tick in 1...30 {
            let now = start.addingTimeInterval(Double(tick) * 0.5)
            let action = health.check(now: now, engineRunning: false, lastAction: last, lastBuffer: nil, glassesMic: true)
            if action != .wait {
                actions.append(action)
                XCTAssertGreaterThanOrEqual(now.timeIntervalSince(last), 2)
                last = now
            }
        }
        XCTAssertEqual(Array(actions.prefix(5)), [.resume, .rebuild, .rebuildWithoutFilter, .rebuildWithoutFilter, .phoneMic])
    }
}

final class FrameTests: XCTestCase {
    private func image(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 1_080, height: 1_920)).image {
            color.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1_080, height: 1_920))
        }
    }

    func testCommentaryOnlyWhenSceneChanges() {
        var scene = SceneChange()
        XCTAssertTrue(scene.isNew(image(.black)))
        XCTAssertFalse(scene.isNew(image(.black)))
        XCTAssertTrue(scene.isNew(image(.white)))
        XCTAssertFalse(scene.isNew(image(.white)))
    }

    func testJPEGIsScaled() throws {
        let decoded = try XCTUnwrap(UIImage(data: FrameEncoder.jpeg(image(.red), maxSide: 1_024, quality: 0.7)))
        XCTAssertEqual(max(decoded.size.width, decoded.size.height) * decoded.scale, 1_024, accuracy: 1)
    }

    func testFPSMeter() {
        var meter = FPSMeter()
        var result: [Int] = []
        for i in 0...95 {
            if let fps = meter.tick(Date(timeIntervalSince1970: Double(i) / 30)) { result.append(fps) }
        }
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.allSatisfy { abs($0 - 30) <= 1 }, "\(result)")
    }
}

final class StubProtocol: URLProtocol {
    static var status = 200
    static var reply = Data()
    static var request: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.request = request
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.reply)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ClaudeTests: XCTestCase {
    private func client() -> ClaudeClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return ClaudeClient(apiKey: "test-key", model: "claude-sonnet-5-6", session: URLSession(configuration: config))
    }

    func testAnswerSkipsThinkingBlocks() async throws {
        StubProtocol.status = 200
        StubProtocol.reply = Data(#"{"content":[{"type":"thinking","thinking":"x"},{"type":"text","text":"Qizil sim kuygan."}]}"#.utf8)
        let answer = try await client().ask("Qaysi sim?", jpeg: Data([1]), history: [])
        XCTAssertEqual(answer, "Qizil sim kuygan.")
        XCTAssertEqual(StubProtocol.request?.value(forHTTPHeaderField: "x-api-key"), "test-key")
    }

    func testErrorsAreExplained() async {
        StubProtocol.status = 401
        StubProtocol.reply = Data(#"{"error":{"message":"invalid x-api-key"}}"#.utf8)
        do {
            _ = try await client().ask("?", jpeg: nil, history: [])
            XCTFail("xato kutilgan edi")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("kaliti noto'g'ri"))
        }
    }

    func testBodyHasPhotoAndHistory() throws {
        let body = ClaudeClient.body(
            model: "m", question: "Yangi", jpeg: Data([1, 2]), history: [.init(question: "Eski", answer: "Javob")])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["user", "assistant", "user"])
        let content = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["image", "text"])
    }
}

/// Gemini o'rnidagi mahalliy server: haqiqiy WebSocket orqali suhbat oqimini tekshiradi.
final class FakeGemini {
    let listener: NWListener
    var received: [[String: Any]] = []
    var onMessage: (([String: Any], FakeGemini) -> Void)?
    private var connection: NWConnection?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            self?.connection = connection
            connection.start(queue: .main)
            self?.receive(connection)
        }
    }

    func start() async -> UInt16 {
        await withCheckedContinuation { done in
            listener.stateUpdateHandler = { [listener] state in
                if case .ready = state { done.resume(returning: listener.port!.rawValue) }
            }
            listener.start(queue: .main)
        }
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil else { return }
            if let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                self.received.append(json)
                self.onMessage?(json, self)
            }
            self.receive(connection)
        }
    }

    func send(_ text: String) {
        let context = NWConnection.ContentContext(
            identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
        connection?.send(content: Data(text.utf8), contentContext: context, completion: .idempotent)
    }

    func drop() { connection?.cancel() }
}

@MainActor
final class GeminiTests: XCTestCase {
    func testFullConversationWithClaudeToolAndReconnect() async throws {
        let server = try FakeGemini()
        let port = await server.start()
        var setups = 0
        server.onMessage = { json, server in
            if json["setup"] != nil {
                setups += 1
                server.send(#"{"setupComplete":{}}"#)
                server.send(#"{"sessionResumptionUpdate":{"resumable":true,"newHandle":"h1"}}"#)
            }
            if let input = json["realtimeInput"] as? [String: Any], input["text"] != nil {
                server.send(#"{"toolCall":{"functionCalls":[{"id":"1","name":"ask_claude","args":{"question":"Bu nima?"}}]}}"#)
            }
            if json["toolResponse"] != nil {
                server.send(#"{"serverContent":{"outputTranscription":{"text":"Bu motor."},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AAAAAA=="}}]}}}"#)
                server.send(#"{"serverContent":{"turnComplete":true}}"#)
            }
        }

        let client = GeminiLiveClient()
        let spoke = expectation(description: "ovoz keldi")
        let finished = expectation(description: "javob tugadi")
        let reconnected = expectation(description: "qayta ulandi")
        var ready = 0
        var text = ""
        client.onEvent = { event in
            switch event {
            case .ready:
                ready += 1
                if ready == 1 {
                    client.sendFrame(Data([1, 2, 3]))
                    client.sendAudio(Data([0, 0]))
                    client.sendText("Bu nima?")
                } else {
                    reconnected.fulfill()
                }
            case .toolCall(let id, let name, let question):
                XCTAssertEqual(question, "Bu nima?")
                client.sendToolResponse(id: id, name: name, result: "Bu motor.")
            case .assistantText(let part): text += part
            case .audio(let data):
                XCTAssertEqual(data.count, 4)
                spoke.fulfill()
            case .turnComplete:
                finished.fulfill()
                server.drop()
            default: break
            }
        }
        client.connect(.init(
            apiKey: "k", model: "gemini-3.1-flash-live-preview", systemPrompt: "s",
            usesClaude: true, endpoint: "ws://127.0.0.1:\(port)/live"))
        await fulfillment(of: [spoke, finished, reconnected], timeout: 30)
        XCTAssertEqual(text, "Bu motor.")

        let inputs = server.received.compactMap { $0["realtimeInput"] as? [String: Any] }
        XCTAssertTrue(inputs.contains { $0["video"] != nil }, "kadr yuborilmadi")
        XCTAssertTrue(inputs.contains { $0["audio"] != nil }, "ovoz yuborilmadi")
        let second = server.received.compactMap { $0["setup"] as? [String: Any] }.last
        XCTAssertEqual((second?["sessionResumption"] as? [String: Any])?["handle"] as? String, "h1")
        client.disconnect()
        server.listener.cancel()
    }

    func testClaudeToolIsOnlyOfferedInClaudeMode() {
        let plain = GeminiLiveClient.setup(.init(apiKey: "", model: "m", systemPrompt: ""), handle: nil)
        XCTAssertNil(plain["tools"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(plain))
    }

    func testHistorySurvivesRestart() {
        let file = URL.temporaryDirectory.appending(path: "\(UUID()).json")
        History(file: file).add([TranscriptLine(role: .user, text: "Salom")])
        XCTAssertEqual(History(file: file).items.first?.title, "Salom")
    }
}
