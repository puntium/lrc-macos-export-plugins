#!/usr/bin/env swift

// import_to_photos.swift — Import image files into a named Photos.app album.
//
// This is the source for the compiled binary inside ImportToPhotos.app.
// It must be compiled into a .app bundle (not run as a script) because:
//   - #!/usr/bin/env swift attributes TCC identity to /usr/bin/swift, and
//     macOS won't grant Photos access to the Swift interpreter itself.
//   - A standalone ad-hoc binary without a bundle gets silently denied by
//     TCC with no permission prompt shown to the user.
//   - A .app bundle with Info.plist containing NSPhotoLibraryUsageDescription
//     gets its own TCC identity, so macOS shows a proper permission dialog.
//   - The caller (Lightroom plugin) must use "open -W <app> --args ..." to
//     launch this, not call the binary directly, so that macOS treats it as
//     its own process with independent TCC context rather than inheriting
//     Lightroom's (which has no Photos access).
//
// Build:
//   swiftc import_to_photos.swift \
//     -o ImportToPhotos.app/Contents/MacOS/import_to_photos \
//     -framework Photos
//   codesign -f -s - ImportToPhotos.app
//
// Usage:
//   open -W ImportToPhotos.app --args --list-albums [--output <file>]
//   open -W ImportToPhotos.app --args <album-name> <file> [file …]
//
// Exit codes:
//   1 — bad arguments
//   2 — photo library authorization denied
//   3 — import/album creation failed

import Foundation
import Photos

// -- Args --------------------------------------------------------------------

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "--list-albums" {
    // Read-only access is needed to list albums
    let sema = DispatchSemaphore(value: 0)
    var authStatus: PHAuthorizationStatus = .notDetermined
    PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
        authStatus = status
        sema.signal()
    }
    sema.wait()
    guard authStatus == .authorized || authStatus == .limited else {
        fputs("Photo library access denied (status \(authStatus.rawValue)).\n", stderr)
        exit(2)
    }

    // Collect album names
    var lines: [String] = []
    let result = PHAssetCollection.fetchAssetCollections(
        with: .album, subtype: .any, options: nil
    )
    result.enumerateObjects { collection, _, _ in
        if let title = collection.localizedTitle {
            lines.append(title)
        }
    }
    let output = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")

    // Write to --output file if specified, otherwise stdout
    if let outputIdx = args.firstIndex(of: "--output"), outputIdx + 1 < args.count {
        let outputPath = args[outputIdx + 1]
        do {
            try output.write(toFile: outputPath, atomically: true, encoding: .utf8)
        } catch {
            fputs("Failed to write output file: \(error.localizedDescription)\n", stderr)
            exit(3)
        }
    } else {
        print(output, terminator: "")
    }
    exit(0)
}

guard args.count >= 2 else {
    fputs("Usage: import_to_photos.swift [--list-albums | <album-name> <file> …]\n", stderr)
    exit(1)
}

let albumName = args[0]
let filePaths = Array(args.dropFirst())

// -- Authorization -----------------------------------------------------------

let sema = DispatchSemaphore(value: 0)
var authStatus: PHAuthorizationStatus = .notDetermined

PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
    authStatus = status
    sema.signal()
}
sema.wait()

guard authStatus == .authorized || authStatus == .limited else {
    fputs("Photo library access denied (status \(authStatus.rawValue)).\n", stderr)
    exit(2)
}

// -- Import ------------------------------------------------------------------

func findOrCreateAlbum(named name: String) throws -> PHAssetCollection {
    // Look for an existing album with this title.
    let fetchOptions = PHFetchOptions()
    fetchOptions.predicate = NSPredicate(format: "title == %@", name)
    let existing = PHAssetCollection.fetchAssetCollections(
        with: .album, subtype: .any, options: fetchOptions
    )
    if let album = existing.firstObject {
        return album
    }

    // Create a new one.
    var placeholder: PHObjectPlaceholder?
    try PHPhotoLibrary.shared().performChangesAndWait {
        let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(
            withTitle: name
        )
        placeholder = request.placeholderForCreatedAssetCollection
    }

    guard let localID = placeholder?.localIdentifier else {
        throw NSError(domain: "ImportToPhotos", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "Failed to create album."])
    }

    let created = PHAssetCollection.fetchAssetCollections(
        withLocalIdentifiers: [localID], options: nil
    )
    guard let album = created.firstObject else {
        throw NSError(domain: "ImportToPhotos", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "Could not fetch newly created album."])
    }
    return album
}

do {
    let album = try findOrCreateAlbum(named: albumName)

    try PHPhotoLibrary.shared().performChangesAndWait {
        let assetRequests = filePaths.compactMap { path -> PHAssetChangeRequest? in
            let url = URL(fileURLWithPath: path)
            return PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }

        let placeholders = assetRequests.compactMap { $0.placeholderForCreatedAsset }

        guard let albumChangeRequest = PHAssetCollectionChangeRequest(for: album) else {
            return
        }
        albumChangeRequest.addAssets(placeholders as NSFastEnumeration)
    }
} catch {
    fputs("Import failed: \(error.localizedDescription)\n", stderr)
    exit(3)
}
