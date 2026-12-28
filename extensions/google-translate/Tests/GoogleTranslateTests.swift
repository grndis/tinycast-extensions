import Foundation
import Testing

@testable import google_translate

struct GoogleTranslateTests {
    @Test func parsesSentenceListAndDetection() throws {
        let data = Data(
            """
            [[["Halo dunia","Hello world",null,null,10],["!","!",null,null,10]],null,"en",null,null,null,1.0,[]]
            """.utf8)
        let parsed = try GoogleTranslate.parse(data)
        #expect(parsed.text == "Halo dunia!")
        #expect(parsed.detected == "en")
        #expect(parsed.pronunciation == nil)
    }

    @Test func readsThePronunciationRaycastReads() throws {
        let data = Data(
            """
            [[["こんにちは","Halo",null,null,10],["","","こんにちは"]] ,null,"ja"]
            """.utf8)
        let parsed = try GoogleTranslate.parse(data)
        #expect(parsed.pronunciation == "こんにちは")
    }

    @Test func rejectsUnreadableAnswers() {
        #expect(throws: GoogleTranslateError.self) {
            try GoogleTranslate.parse(Data("{\"error\":\"nope\"}".utf8))
        }
        #expect(throws: GoogleTranslateError.self) {
            try GoogleTranslate.parse(Data("[[],null,\"en\"]".utf8))
        }
    }

    @Test func buildsGETAndPOSTRequests() {
        let short = GoogleTranslate.request(for: "hello", from: "auto", to: "id")
        #expect(short.httpMethod == "GET")
        #expect(short.url?.host() == "translate.google.com")
        let query = short.url?.absoluteString ?? ""
        #expect(query.contains("sl=auto"))
        #expect(query.contains("tl=id"))
        #expect(query.contains("q=hello"))

        let long = GoogleTranslate.request(for: String(repeating: "a", count: 2000), from: "en", to: "id")
        #expect(long.httpMethod == "POST")
        #expect(long.httpBody != nil)
        #expect((long.url?.absoluteString ?? "").contains("q=") == false)
    }

    @Test func namesKnownLanguagesAndFallsBackToCode() {
        #expect(TranslateLanguages.name(of: "id") == "Indonesian")
        #expect(TranslateLanguages.name(of: "xx") == "xx")
        #expect(TranslateLanguages.supported.first == TranslateLanguages.auto)
    }

    @Test func proxyParsesHostAndPort() {
        let config = GoogleTranslate.proxyConfiguration("http://proxy.example.com:8080")
        #expect(config?[kCFNetworkProxiesHTTPProxy as String] as? String == "proxy.example.com")
        #expect(config?[kCFNetworkProxiesHTTPPort as String] as? Int == 8080)
        #expect(GoogleTranslate.proxyConfiguration("not a url") == nil)
    }
}

@Suite struct TranslateStrategyTests {
    actor Calls {
        private(set) var seen: [(String, String, String)] = []
        func add(_ text: String, _ from: String, _ to: String) { seen.append((text, from, to)) }
    }

    private static func fake(calls: Calls, detected: String = "id") -> TranslateStrategy.Translate {
        { text, from, to in
            await calls.add(text, from, to)
            return TranslationResult(text: "\(to):\(text)", detected: from == "auto" ? detected : from, target: to)
        }
    }

    @Test func sameLanguageComparesPrimarySubtag() {
        #expect(TranslateStrategy.sameLanguage("en", "en-US"))
        #expect(!TranslateStrategy.sameLanguage("en", "id"))
        #expect(!TranslateStrategy.sameLanguage("", "en"))
    }

    @Test func autoDetectUsesTheSecondTargetWhenTheTextIsAlreadyInTheFirst() async throws {
        let calls = Calls()
        let result = try await TranslateStrategy.simple(
            "hello", from: "auto", targets: ["en", "id"], translate: Self.fake(calls: calls, detected: "en"))
        #expect(result.target == "id")
        #expect(await calls.seen.count == 2)
    }

    @Test func prioritizeCrossLanguagePutsSameLanguageResultsLast() async throws {
        let calls = Calls()
        let translate = Self.fake(calls: calls)
        let plain = try await TranslateStrategy.multi(
            "halo", from: "auto", targets: ["id", "en"], prioritizeCrossLanguage: false, translate: translate)
        #expect(plain.map(\.target) == ["id", "en"])
        let prioritized = try await TranslateStrategy.multi(
            "halo", from: "auto", targets: ["id", "en"], prioritizeCrossLanguage: true, translate: translate)
        #expect(prioritized.map(\.target) == ["en", "id"])
    }

    @Test func doubleWayAutoTranslatesBackIntoTheDetectedLanguage() async throws {
        let calls = Calls()
        let results = try await TranslateStrategy.doubleWay(
            "halo", from: "auto", targets: ["en"], translate: Self.fake(calls: calls))
        #expect(results.map(\.target) == ["en", "id"])
        #expect(results[1].text == "id:en:halo")
    }

    @Test func doubleWayFixedSourceRunsBothDirectionsOnTheTypedText() async throws {
        let calls = Calls()
        let results = try await TranslateStrategy.doubleWay(
            "halo", from: "id", targets: ["en"], translate: Self.fake(calls: calls))
        #expect(results.map(\.target) == ["en", "id"])
        #expect(await calls.seen.map(\.0) == ["halo", "halo"])
    }
}
