import Foundation

/// The languages the pickers offer, with Google's codes.
struct TranslateLanguage: Sendable, Equatable, Identifiable {
    let code: String
    let name: String
    var id: String { code }
}

enum TranslateLanguages {
    static let auto = TranslateLanguage(code: "auto", name: "Auto-Detect")

    /// The common Google Translate languages; any other code still works when typed into preferences.
    static let supported: [TranslateLanguage] = [
        auto,
        .init(code: "af", name: "Afrikaans"), .init(code: "sq", name: "Albanian"),
        .init(code: "am", name: "Amharic"), .init(code: "ar", name: "Arabic"),
        .init(code: "hy", name: "Armenian"), .init(code: "as", name: "Assamese"),
        .init(code: "ay", name: "Aymara"), .init(code: "az", name: "Azerbaijani"),
        .init(code: "eu", name: "Basque"), .init(code: "be", name: "Belarusian"),
        .init(code: "bn", name: "Bengali"), .init(code: "bs", name: "Bosnian"),
        .init(code: "bg", name: "Bulgarian"), .init(code: "ca", name: "Catalan"),
        .init(code: "ceb", name: "Cebuano"), .init(code: "zh-CN", name: "Chinese (Simplified)"),
        .init(code: "zh-TW", name: "Chinese (Traditional)"), .init(code: "co", name: "Corsican"),
        .init(code: "hr", name: "Croatian"), .init(code: "cs", name: "Czech"),
        .init(code: "da", name: "Danish"), .init(code: "nl", name: "Dutch"),
        .init(code: "en", name: "English"), .init(code: "eo", name: "Esperanto"),
        .init(code: "et", name: "Estonian"), .init(code: "tl", name: "Filipino"),
        .init(code: "fi", name: "Finnish"), .init(code: "fr", name: "French"),
        .init(code: "fy", name: "Frisian"), .init(code: "gl", name: "Galician"),
        .init(code: "ka", name: "Georgian"), .init(code: "de", name: "German"),
        .init(code: "el", name: "Greek"), .init(code: "gn", name: "Guarani"),
        .init(code: "gu", name: "Gujarati"), .init(code: "ht", name: "Haitian Creole"),
        .init(code: "ha", name: "Hausa"), .init(code: "haw", name: "Hawaiian"),
        .init(code: "he", name: "Hebrew"), .init(code: "hi", name: "Hindi"),
        .init(code: "hmn", name: "Hmong"), .init(code: "hu", name: "Hungarian"),
        .init(code: "is", name: "Icelandic"), .init(code: "ig", name: "Igbo"),
        .init(code: "id", name: "Indonesian"), .init(code: "ga", name: "Irish"),
        .init(code: "it", name: "Italian"), .init(code: "ja", name: "Japanese"),
        .init(code: "jv", name: "Javanese"), .init(code: "kn", name: "Kannada"),
        .init(code: "kk", name: "Kazakh"), .init(code: "km", name: "Khmer"),
        .init(code: "ko", name: "Korean"), .init(code: "ku", name: "Kurdish (Kurmanji)"),
        .init(code: "ky", name: "Kyrgyz"), .init(code: "lo", name: "Lao"),
        .init(code: "la", name: "Latin"), .init(code: "lv", name: "Latvian"),
        .init(code: "lt", name: "Lithuanian"), .init(code: "lb", name: "Luxembourgish"),
        .init(code: "mk", name: "Macedonian"), .init(code: "mg", name: "Malagasy"),
        .init(code: "ms", name: "Malay"), .init(code: "ml", name: "Malayalam"),
        .init(code: "mt", name: "Maltese"), .init(code: "mi", name: "Maori"),
        .init(code: "mr", name: "Marathi"), .init(code: "mn", name: "Mongolian"),
        .init(code: "my", name: "Myanmar (Burmese)"), .init(code: "ne", name: "Nepali"),
        .init(code: "no", name: "Norwegian"), .init(code: "ny", name: "Chichewa"),
        .init(code: "ps", name: "Pashto"), .init(code: "fa", name: "Persian"),
        .init(code: "pl", name: "Polish"), .init(code: "pt", name: "Portuguese"),
        .init(code: "pt-PT", name: "Portuguese (Portugal)"), .init(code: "pa", name: "Punjabi"),
        .init(code: "ro", name: "Romanian"), .init(code: "ru", name: "Russian"),
        .init(code: "sm", name: "Samoan"), .init(code: "gd", name: "Scots Gaelic"),
        .init(code: "sr", name: "Serbian"), .init(code: "st", name: "Sesotho"),
        .init(code: "sn", name: "Shona"), .init(code: "sd", name: "Sindhi"),
        .init(code: "si", name: "Sinhala"), .init(code: "sk", name: "Slovak"),
        .init(code: "sl", name: "Slovenian"), .init(code: "so", name: "Somali"),
        .init(code: "es", name: "Spanish"), .init(code: "su", name: "Sundanese"),
        .init(code: "sw", name: "Swahili"), .init(code: "sv", name: "Swedish"),
        .init(code: "tg", name: "Tajik"), .init(code: "ta", name: "Tamil"),
        .init(code: "te", name: "Telugu"), .init(code: "th", name: "Thai"),
        .init(code: "tr", name: "Turkish"), .init(code: "tk", name: "Turkmen"),
        .init(code: "uk", name: "Ukrainian"), .init(code: "ur", name: "Urdu"),
        .init(code: "ug", name: "Uyghur"), .init(code: "uz", name: "Uzbek"),
        .init(code: "vi", name: "Vietnamese"), .init(code: "cy", name: "Welsh"),
        .init(code: "xh", name: "Xhosa"), .init(code: "yi", name: "Yiddish"),
        .init(code: "yo", name: "Yoruba"), .init(code: "zu", name: "Zulu"),
    ]

    static func name(of code: String) -> String {
        if let language = supported.first(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }) {
            return language.name
        }
        return code
    }
}
