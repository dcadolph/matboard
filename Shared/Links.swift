import Foundation

/// Links builds and reads the matboard:// links the widget opens the app with.
enum Links {
    /// Scheme is the app's URL scheme.
    static let scheme = "matboard"

    /// Setup opens the app's main screen.
    static let setup = URL(string: "matboard://setup")!

    /// Privacy is the privacy policy on the web.
    static let privacy = URL(string: "https://github.com/dcadolph/matboard/blob/main/PRIVACY.md")!
    /// Support is where to report a problem or ask a question.
    static let support = URL(string: "https://github.com/dcadolph/matboard/issues")!

    /// Target is where a link points.
    enum Target: Equatable {
        /// Setup is the main screen.
        case setup
        /// Photo is one photo of one pool, on a widget with a hidden start.
        case photo(poolKey: String, assetID: String, start: Int)
        /// Prepare opens the app and prepares one pool first.
        case prepare(poolKey: String)
    }

    /// Prepare returns the link that opens the app and prepares a pool first.
    static func prepare(poolKey: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "prepare"
        parts.queryItems = [URLQueryItem(name: "pool", value: poolKey)]
        return parts.url ?? setup
    }

    /// Photo returns the link that opens one photo full screen. Start is the widget's hidden start, so Next
    /// can follow the widget.
    static func photo(poolKey: String, assetID: String, start: Int) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "photo"
        parts.queryItems = [
            URLQueryItem(name: "pool", value: poolKey), URLQueryItem(name: "asset", value: assetID),
            URLQueryItem(name: "start", value: String(start)),
        ]
        return parts.url ?? setup
    }

    /// Parse reads a link, returning nil for links that are not Matboard's.
    static func parse(_ url: URL) -> Target? {
        guard url.scheme == scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        switch parts.host {
        case "photo":
            let items = parts.queryItems ?? []
            guard
                let pool = items.first(where: { $0.name == "pool" })?.value,
                let asset = items.first(where: { $0.name == "asset" })?.value
            else { return .setup }
            let start = items.first(where: { $0.name == "start" })?.value.flatMap(Int.init) ?? 0
            return .photo(poolKey: pool, assetID: asset, start: start)
        case "prepare":
            guard let pool = parts.queryItems?.first(where: { $0.name == "pool" })?.value else { return .setup }
            return .prepare(poolKey: pool)
        default:
            return .setup
        }
    }
}

/// WidgetKinds names the widgets WidgetKit knows Matboard by.
enum WidgetKinds {
    /// Photo is the photo widget's kind.
    static let photo = "PhotoWidget"
}
