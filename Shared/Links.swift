import Foundation

/// Links builds and reads the matboard:// links the widget opens the app with.
enum Links {
    /// Scheme is the app's URL scheme.
    static let scheme = "matboard"

    /// Setup opens the app's main screen.
    static let setup = URL(string: "matboard://setup")!

    /// Target is where a link points.
    enum Target: Equatable {
        /// Setup is the main screen.
        case setup
        /// Photo is one photo of one pool.
        case photo(poolKey: String, assetID: String)
    }

    /// Photo returns the link that opens one photo full screen.
    static func photo(poolKey: String, assetID: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "photo"
        parts.queryItems = [URLQueryItem(name: "pool", value: poolKey), URLQueryItem(name: "asset", value: assetID)]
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
            return .photo(poolKey: pool, assetID: asset)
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
