import DiscDeckCore
import Foundation

extension DiscDeckSelfTest {
    static func testLocalizationCatalogs() throws {
        let expectedLanguages = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es", "pt-BR", "ru"]
        try assertEqual(L10n.supportedLanguages, expectedLanguages, "Must ship all 10 supported languages")
        try assertTrue(L10n.resourceBundle != nil, "L10n resource bundle must resolve in test builds")

        func loadTable(_ tableName: String, language: String) throws -> [String: String] {
            guard let bundle = L10n.bundle(forLanguage: language),
                  let url = bundle.url(forResource: tableName, withExtension: "strings") else {
                throw AssertionFailure(description: "Missing \(tableName).strings for language \(language)")
            }
            guard let dict = NSDictionary(contentsOf: url) as? [String: String] else {
                throw AssertionFailure(description: "Failed to parse \(tableName).strings for language \(language)")
            }
            return dict
        }

        let placeholderRegex = try NSRegularExpression(pattern: "%(?:[0-9]+\\$)?(?:\\.[0-9]+)?(?:ll[du]|ld|lu|@|d|u|f|s)")
        func placeholders(in text: String) -> [String] {
            let range = NSRange(text.startIndex..., in: text)
            return placeholderRegex.matches(in: text, range: range).compactMap { match in
                Range(match.range, in: text).map { String(text[$0]) }
            }.sorted()
        }

        func containsHanIdeograph(_ text: String) -> Bool {
            text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }

        let english = try loadTable("Localizable", language: "en")
        try assertTrue(english.count >= 900, "Expected complete base catalog, found \(english.count) keys")

        let nonCJKLanguages = Set(["en", "ko", "de", "fr", "es", "pt-BR", "ru"])
        let sampleKeys = [
            "common.cancel",
            "toolbar.eject",
            "mode.blank.vat.title",
            "disc_state.writable_udf",
            "sheet.burn.title_default",
            "error.drive_not_found.title"
        ]

        for lang in expectedLanguages {
            let infoPlist = try loadTable("InfoPlist", language: lang)
            try assertTrue(!(infoPlist["CFBundleDisplayName"] ?? "").isEmpty, "Missing CFBundleDisplayName in \(lang)")
            try assertTrue(!(infoPlist["CFBundleName"] ?? "").isEmpty, "Missing CFBundleName in \(lang)")

            let table = try loadTable("Localizable", language: lang)
            let missing = Set(english.keys).subtracting(table.keys).sorted()
            let extra = Set(table.keys).subtracting(english.keys).sorted()
            try assertTrue(missing.isEmpty, "Language \(lang) missing \(missing.count) keys: \(missing.prefix(5))")
            try assertTrue(extra.isEmpty, "Language \(lang) has \(extra.count) extra keys: \(extra.prefix(5))")

            var translatedCount = 0
            for (key, enValue) in english {
                guard let value = table[key] else { continue }
                try assertTrue(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               "Empty translation for \(key) in \(lang)")
                try assertEqual(placeholders(in: value), placeholders(in: enValue),
                                "Placeholder mismatch for \(key) in \(lang)")
                if nonCJKLanguages.contains(lang) {
                    try assertTrue(!containsHanIdeograph(value),
                                   "Stray CJK character in \(lang) for key \(key): \(value)")
                }
                if value != enValue {
                    translatedCount += 1
                }
            }

            if lang != "en" {
                let ratio = Double(translatedCount) / Double(english.count)
                try assertTrue(ratio > 0.90,
                               "Language \(lang) has low translation coverage: \(translatedCount)/\(english.count)")
            }

            try L10n.withLanguage(lang) {
                try assertEqual(L10n.activeLanguage, lang)
                for key in sampleKeys {
                    let resolved = L10n.tr(key)
                    try assertTrue(!resolved.isEmpty && resolved != key, "Unresolved key \(key) in \(lang)")
                }
                let formattedSpeed = BurnSpeedOption(speedKBps: 5540, mediaClass: .dvd).label
                try assertTrue(formattedSpeed.contains("4x") && formattedSpeed.contains("MB/s"),
                               "Malformed speed label in \(lang): \(formattedSpeed)")
                let zeroBytes = ByteFormatting.string(from: 0)
                try assertTrue(zeroBytes.contains("0"), "Malformed zero-byte label in \(lang): \(zeroBytes)")

                let diagnosis = DiscDiagnosisEngine.emptyDriveDiagnosis()
                try assertTrue(!diagnosis.headline.isEmpty && !diagnosis.explanation.isEmpty)

                // Verify raw Simplified Chinese engine diagnostics never leak into alert body for non-zh-Hans locales
                let rawErr = "刻录中有错误数据。\nDRStatusError=0x80020062"
                let info = BurnEngineError.presentable(from: BurnEngineError.burnFailed(rawErr))
                if lang == "zh-Hans" {
                    try assertEqual(info.message, "刻录中有错误数据。")
                } else {
                    try assertEqual(info.message, L10n.tr("error.burn_failed.fallback"),
                                    "Non-zh-Hans locale \(lang) must use localized fallback")
                    if nonCJKLanguages.contains(lang) {
                        try assertTrue(!containsHanIdeograph(info.message),
                                       "Leaked CJK into alert body for \(lang): \(info.message)")
                    }
                }
            }
        }

        // Verify fallback & regional alias mapping
        let aliases: [(String, String)] = [
            ("zh-TW", "zh-Hant"),
            ("zh-HK", "zh-Hant"),
            ("zh-Hant-TW", "zh-Hant"),
            ("zh-CN", "zh-Hans"),
            ("zh-SG", "zh-Hans"),
            ("pt-PT", "pt-BR"),
            ("pt", "pt-BR"),
            ("ja-JP", "ja"),
            ("ko-KR", "ko"),
            ("de-AT", "de"),
            ("fr-CA", "fr"),
            ("es-MX", "es"),
            ("ru-RU", "ru"),
            ("en-GB", "en"),
            ("xx-ZZ", "en")
        ]
        for (input, expected) in aliases {
            try L10n.withLanguage(input) {
                try assertEqual(L10n.activeLanguage, expected, "Locale alias \(input)")
            }
        }
    }
}
