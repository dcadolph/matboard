import Photos

/// PhotoAccess is the one way to Photos. iOS shows its access prompt by itself the first time an app
/// reads the library, so every read goes through here and finds nothing until access was given.
/// Only AppModel.requestAccessNow asks for access.
enum PhotoAccess {
    /// Status is the current access. Reading it never shows the prompt.
    static var status: PHAuthorizationStatus {
        #if DEBUG
        if let testStatus { return testStatus }
        #endif
        return PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// Readable reports whether Matboard may read any photos from the library.
    static var readable: Bool { allowsReading(status) }

    /// Whole reports whether Matboard sees the whole library, so a photo it cannot find is deleted.
    static var whole: Bool { status == .authorized }

    /// AllowsReading reports whether a status lets Matboard read any photos.
    static func allowsReading(_ status: PHAuthorizationStatus) -> Bool {
        status == .authorized || status == .limited
    }

    /// Assets returns the photos matching options.
    static func assets(_ options: PHFetchOptions?) -> PHFetchResult<PHAsset> {
        readable ? PHAsset.fetchAssets(with: options) : PHFetchResult()
    }

    #if DEBUG
    /// TestStatus stands in for the real access in tests.
    nonisolated(unsafe) static var testStatus: PHAuthorizationStatus?
    /// AlsoGone holds photos that tests keep Photos from returning, as when the Hidden album is locked.
    nonisolated(unsafe) static var alsoGone: Set<String> = []
    #endif

    /// Assets returns the photos with the given local identifiers.
    static func assets(ids: [String], _ options: PHFetchOptions? = nil) -> PHFetchResult<PHAsset> {
        #if DEBUG
        let ids = ids.filter { !alsoGone.contains($0) }
        #endif
        guard readable, !ids.isEmpty else { return PHFetchResult() }
        return PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options)
    }

    /// Assets returns an album's photos.
    static func assets(in album: PHAssetCollection, _ options: PHFetchOptions?) -> PHFetchResult<PHAsset> {
        readable ? PHAsset.fetchAssets(in: album, options: options) : PHFetchResult()
    }

    /// CloudIDs returns the identifier each photo has on every device, by local identifier, and leaves
    /// out photos that have none. It can be slow, so ask for many at once and never on the main thread.
    static func cloudIDs(_ ids: [String]) -> [String: String] {
        guard readable, !ids.isEmpty else { return [:] }
        return PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: ids).compactMapValues { result in
            guard let id = try? result.get() else { return nil }
            if #available(iOS 18.2, *) { return id.archivalStringValue }
            return id.stringValue
        }
    }

    /// Album returns the album with a local identifier.
    static func album(_ id: String) -> PHAssetCollection? {
        guard readable else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Albums returns the albums of one kind.
    static func albums(
        _ type: PHAssetCollectionType, _ subtype: PHAssetCollectionSubtype
    ) -> PHFetchResult<PHAssetCollection> {
        readable ? PHAssetCollection.fetchAssetCollections(with: type, subtype: subtype, options: nil) : PHFetchResult()
    }
}
