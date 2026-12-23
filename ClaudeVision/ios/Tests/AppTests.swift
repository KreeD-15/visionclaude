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

    func testOnlyTheAnswerAfterSearchIsRead() async throws {
        StubProtocol.status = 200
        StubProtocol.reply = Data(#"{"stop_reason":"end_turn","content":[{"type":"text","text":"Qarayman."},{"type":"web_search_tool_result","content":[]},{"type":"text","text":"Bugun "},{"type":"text","text":"quyoshli."}]}"#.utf8)
        let answer = try await client().ask("Ob-havo?", jpeg: nil, history: [])
        XCTAssertEqual(answer, "Bugun quyoshli.")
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

    func refuse() {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
        metadata.closeCode = .protocolCode(.policyViolation)
        connection?.send(
            content: Data("search not allowed".utf8),
            contentContext: .init(identifier: "c", metadata: [metadata]), completion: .idempotent)
    }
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
            case .toolCall(let call):
                XCTAssertEqual(call.text("question"), "Bu nima?")
                client.sendToolResponse(id: call.id, name: call.name, result: "Bu motor.")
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

@MainActor
final class AgentTests: XCTestCase {
    private func setup(full: Bool) -> [String: Any] {
        GeminiLiveClient.setup(.init(
            apiKey: "", model: "gemini-3.1-flash-live-preview", systemPrompt: "", usesClaude: true,
            tools: AgentTools.declarations, webSearch: true, pauseMs: 2_200), handle: nil, full: full)
    }

    func testSetupOffersSearchToolsAndPatientListening() throws {
        let value = setup(full: true)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(value))
        let tools = try XCTUnwrap(value["tools"] as? [[String: Any]])
        XCTAssertNotNil(tools.first?["googleSearch"])
        let names = (tools.last?["functionDeclarations"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        XCTAssertEqual(names.count, AgentTools.declarations.count + 1)
        XCTAssertTrue(names.contains("set_reminder") && names.contains("ask_claude"))
        let vad = (value["realtimeInputConfig"] as? [String: Any])?["automaticActivityDetection"] as? [String: Any]
        XCTAssertEqual(vad?["silenceDurationMs"] as? Int, 2_200)
        XCTAssertNil((setup(full: false)["tools"] as? [[String: Any]])?.first?["googleSearch"])
    }

    /// Ulanish tugamasdan aytilgan gap yo'qolmaydi, qidiruv rad etilsa ham suhbat ochiladi.
    func testEarlySpeechIsKeptAndSearchRefusalFallsBack() async throws {
        let server = try FakeGemini()
        let port = await server.start()
        let heard = expectation(description: "erta gap yetib keldi")
        var setups = 0
        server.onMessage = { json, server in
            if json["setup"] != nil {
                setups += 1
                if setups == 1 { server.refuse() } else { server.send(#"{"setupComplete":{}}"#) }
            }
            if let audio = (json["realtimeInput"] as? [String: Any])?["audio"] as? [String: Any] {
                XCTAssertEqual(audio["data"] as? String, Data([7, 7]).base64EncodedString())
                heard.fulfill()
            }
        }
        let client = GeminiLiveClient()
        var limited = false
        client.onEvent = {
            if case .limited = $0 { limited = true }
            if case .failed(let text) = $0 { XCTFail(text) }
        }
        client.connect(.init(
            apiKey: "k", model: "m", systemPrompt: "", webSearch: true, endpoint: "ws://127.0.0.1:\(port)/live"))
        client.sendAudio(Data([7, 7]))
        await fulfillment(of: [heard], timeout: 20)
        XCTAssertTrue(limited)
        client.disconnect()
        server.listener.cancel()
    }

    func testDatesAndNumbers() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tashkent")!
        XCTAssertEqual(AgentTools.date("2026-12-24T09:30", calendar: calendar)?.timeIntervalSince1970, 1_798_086_600)
        XCTAssertNil(AgentTools.date("ertaga"))
        XCTAssertEqual(AgentTools.digits("+998 90 123-45-67"), "+998901234567")
        XCTAssertNil(AgentTools.digits("Akmal 2"))
    }

    func testMemoryAndPastReminder() async {
        let memory = Memory(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let agent = AgentTools(memory: memory)
        _ = await agent.run(.init(id: "1", name: "remember", args: ["note": "Mashinam Cobalt"]))
        XCTAssertTrue(Prompts.context(notes: memory.notes).contains("Cobalt"))
        _ = await agent.run(.init(id: "2", name: "forget", args: ["text": "cobalt"]))
        XCTAssertTrue(memory.notes.isEmpty)
        let past = await agent.run(.init(id: "3", name: "set_reminder", args: ["title": "x", "time": "2020-01-01T10:00"]))
        XCTAssertTrue(past.result.hasPrefix("Xato"))
        XCTAssertNil(past.receipt)
    }
}

final class TranslatorTests: XCTestCase {
    private let russian = "Внимание! Перед ремонтом отключите питание устройства"

    func testSpeaksOnceForSteadyForeignText() {
        var watcher = TextWatcher()
        XCTAssertNil(watcher.next(russian), "birinchi kadrda shoshmasin")
        XCTAssertNotNil(watcher.next(russian))
        XCTAssertNil(watcher.next(russian), "takrorlamasin")
        XCTAssertNil(watcher.next("Remove the paper tray and close the cover"))
        XCTAssertNotNil(watcher.next("Remove the paper tray and close the cover"))
    }

    func testUzbekIsNotTranslated() {
        XCTAssertFalse(TextWatcher.isForeign("Eshikni yoping va chiroqni o‘chiring, bu xona uchun kerak"))
        XCTAssertFalse(TextWatcher.isForeign("Ҳужжатлар учун қабул бўлими"))
        XCTAssertTrue(TextWatcher.isForeign(russian))
        XCTAssertTrue(TextWatcher.isForeign("Paper jam. Open the rear door"))
    }

    /// Haqiqiy rasmdan model va xato kodini o'qiydi.
    func testReadsLabelFromPhoto() async {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1_080, height: 1_920)).image {
            UIColor.white.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1_080, height: 1_920))
            let style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 64), .foregroundColor: UIColor.black]
            ("LaserJet M428fdw" as NSString).draw(at: CGPoint(x: 120, y: 700), withAttributes: style)
            ("Paper jam 13.B2" as NSString).draw(at: CGPoint(x: 120, y: 860), withAttributes: style)
        }
        let text = await LabelReader.read(image, codes: true).text
        XCTAssertTrue(text.contains("M428fdw"), text)
        XCTAssertTrue(text.contains("13.B2"), text)
    }
}

@MainActor
final class GuideTests: XCTestCase {
    func testStepsAreShownNumbered() async {
        let agent = AgentTools(memory: Memory(defaults: UserDefaults(suiteName: UUID().uuidString)!))
        let outcome = await agent.run(.init(
            id: "1", name: "show_steps", args: ["title": "Qog'oz tiqilishi", "steps": "1. Tokdan uzing\n- Orqa eshikni oching\n\nQog'ozni torting"]))
        XCTAssertEqual(outcome.receipt, "Qog'oz tiqilishi\n1. Tokdan uzing\n2. Orqa eshikni oching\n3. Qog'ozni torting")
    }

    func testUsageResetsOnPacificMidnight() {
        var now = Date(timeIntervalSince1970: 1_798_009_200) // 2026-12-23 07:00 UTC
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let usage = Usage(defaults: defaults, now: { now })
        usage.addSecond()
        usage.addSecond()
        XCTAssertEqual(Usage(defaults: defaults, now: { now }).seconds, 2)
        XCTAssertEqual(Usage.nextReset(after: now).timeIntervalSince1970, 1_798_012_800)
        now = now.addingTimeInterval(7_200)
        usage.addSecond()
        XCTAssertEqual(usage.seconds, 1)
        XCTAssertTrue(GeminiLiveClient.explain("You exceeded your current quota").contains("limiti tugadi"))
    }
}

final class SpeechTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testAppDoesNotInterruptItselfButPersonCan() {
        var gate = EchoGate(threshold: 0.35)
        let sound = Data([1, 1]), silence = Data(count: 2)
        for i in 0..<20 {
            XCTAssertEqual(gate.pass(sound, level: 0.2, speaking: true, now: start.addingTimeInterval(Double(i) / 10)), [silence])
        }
        XCTAssertEqual(gate.pass(sound, level: 0.7, speaking: true, now: start.addingTimeInterval(3)), [silence])
        XCTAssertEqual(gate.pass(sound, level: 0.7, speaking: true, now: start.addingTimeInterval(3.1)), [silence])
        // Gapning boshi ham birga ketadi.
        XCTAssertEqual(gate.pass(sound, level: 0.7, speaking: true, now: start.addingTimeInterval(3.2)).count, 4)
        XCTAssertEqual(gate.pass(sound, level: 0.3, speaking: true, now: start.addingTimeInterval(3.3)), [sound])
        XCTAssertEqual(gate.pass(sound, level: 0.01, speaking: false, now: start.addingTimeInterval(9)), [sound])
    }

    func testSteadyNoiseIsNotSpeech() {
        var meter = VoiceMeter()
        var last = true
        for _ in 0..<600 { last = meter.isSpeech(0.3) }
        XCTAssertFalse(last, "ustaxona shovqini gap emas")
        XCTAssertTrue(meter.isSpeech(0.9))
    }

    func testLateUserTextStaysAboveReply() {
        var talk = Transcript()
        talk.say("Bu ")
        talk.hear("Bu ")
        talk.say("printer.")
        talk.hear("nima?")
        XCTAssertEqual(talk.lines.map(\.text), ["Bu nima?", "Bu printer."])
        talk.endTurn()
        talk.hear("Rahmat")
        XCTAssertEqual(talk.lines.count, 3)
    }
}

@MainActor
final class RenewalTests: XCTestCase {
    /// Server ulanishni yangilaganda gap kesilmaydi va tayyor natija yo'qolmaydi.
    func testRenewalWaitsForSpeechAndKeepsToolResult() async throws {
        let server = try FakeGemini()
        let port = await server.start()
        let client = GeminiLiveClient()
        var busy = true
        var setups = 0
        var renewedWhileBusy = false
        let delivered = expectation(description: "natija yetib keldi")
        client.isBusy = { busy }
        server.onMessage = { json, server in
            if json["setup"] != nil {
                setups += 1
                if setups == 2, busy { renewedWhileBusy = true }
                server.send(#"{"setupComplete":{}}"#)
                if setups == 1 { server.send(#"{"goAway":{"timeLeft":"30s"}}"#) }
            }
            if let text = (json["realtimeInput"] as? [String: Any])?["text"] as? String {
                XCTAssertEqual(text, "[NATIJA] set_timer: Qo'yildi")
                delivered.fulfill()
            }
        }
        client.onEvent = { event in
            if case .reconnecting = event { client.sendToolResponse(id: "1", name: "set_timer", result: "Qo'yildi") }
        }
        client.connect(.init(apiKey: "k", model: "m", systemPrompt: "", endpoint: "ws://127.0.0.1:\(port)/live"))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(setups, 1)
        busy = false
        await fulfillment(of: [delivered], timeout: 15)
        XCTAssertFalse(renewedWhileBusy)
        client.disconnect()
        server.listener.cancel()
    }
}
