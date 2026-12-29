/// Web browsers are never followed: a video in a tab must not become the record on the turntable.
enum Browsers {
    /// Matched exactly or as a dotted prefix, which covers helpers, beta channels and web apps.
    private static let identifiers = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.apple.WebKit",
        "com.google.Chrome", "org.chromium.Chromium", "org.mozilla", "app.zen-browser.zen",
        "com.microsoft.edgemac", "company.thebrowser", "com.brave.Browser", "com.operasoftware",
        "com.vivaldi.Vivaldi", "com.kagi.kagimacOS", "com.duckduckgo.macos.browser",
        "org.torproject.torbrowser", "ru.yandex.desktop.yandex-browser", "com.openai.atlas",
        "ai.perplexity.comet",
    ]

    static func contains(_ bundleID: String) -> Bool {
        identifiers.contains { bundleID == $0 || bundleID.hasPrefix($0 + ".") }
    }
}
