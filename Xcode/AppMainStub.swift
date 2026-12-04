import Foundation

/// Keeps the application target on the Swift linker.
///
/// The MacRemote module is the `MacRemoteModule` static library. This file
/// does not define an entry point. `MacRemoteMain.c` calls the library's
/// renamed Swift entry point, `MacRemote_main`.
enum MacRemoteAppBundleMarker {}
