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
