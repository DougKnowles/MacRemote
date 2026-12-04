# Open MacRemote in Xcode

MacRemote builds as a Swift package. This page adds an Xcode project for
Build & Run on a Mac with full Xcode. The package layout does not change.
`swift build`, `script/build_and_run.sh`, and `script/package_release.sh`
stay the command-line and release paths.

The generated project compiles the same sources as `Package.swift`. A build
phase, `script/stage_xcode_resources.sh`, then installs the resource bundle,
icons, favicons, connector art, license, and Info.plist keys those scripts
install. The managed Cloudflare helper is not copied into the app. It still
downloads into `~/Library/Application Support/MacRemote/CloudflaredHelper/`
the first time a public link needs it.

## Generate the project

From the repository root:

```bash
brew install xcodegen && xcodegen generate
```

That writes `MacRemote.xcodeproj`, which is gitignored. Run the same command
again after pulling. It replaces the project. Your gitignored signing file
survives.

The resource build phase calls `script/stage_xcode_resources.sh` from the
checkout. Xcode also stores that phase's text in the generated project, so
pulling a change to the phase means running `xcodegen generate` once before
the next build. Later edits to the script itself are picked up from the
checkout without generating again.

`project.yml` and `Xcode/` are excluded from the Swift package target, and
SwiftPM already ignores `*.xcodeproj`. Generating the project does not change
`swift build`.

## Signing

Public releases are signed with a Developer ID. This project does not set
that identity and does not contain a team ID in `project.yml` or
`Xcode/Config/Project.xcconfig`.

Create the gitignored override. For Doug Knowles's personal team
(`3C84LKEGJN`):

```bash
cp Xcode/Config/Signing.local.xcconfig.example Xcode/Config/Signing.local.xcconfig
```

The example already sets `DEVELOPMENT_TEAM = 3C84LKEGJN`. Edit that line if
you use another team. Sign in to Xcode with the Apple ID that owns the team
(Xcode → Settings → Accounts) before the first build. The first build can
ask to register this Mac and create a development profile. Allow it.

`Project.xcconfig` assigns the defaults, then includes the local file.
xcconfig keeps the last assignment, so a name set in `Signing.local.xcconfig`
replaces the default. Settings you change under Signing & Capabilities are
stored in the generated project and disappear the next time you run
`xcodegen generate`. Put anything you need to keep in `Signing.local.xcconfig`.

To launch with an ad-hoc signature and no team, set these in the local file
instead:

```
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = -
DEVELOPMENT_TEAM =
```

The default bundle identifier is `com.macstories.MacRemote`, the same value
`script/build_and_run.sh` and `script/package_release.sh` write. If Automatic
signing says that identifier is already registered to another account, set
your own in the local file:

```
MACREMOTE_BUNDLE_IDENTIFIER = com.example.MacRemote
```

A different identifier is a different app to macOS privacy settings.

There is no entitlements file. The scripts sign without one, and the app is
not sandboxed. Automatic signing still adds the development
application-identifier, and Debug adds the debugger entitlement. That is the
signed-app keychain path `KeychainSecretStore` already describes.

## Build and Run

```bash
open MacRemote.xcodeproj
```

1. Scheme **MacRemote**, destination **My Mac**.
2. Configuration **Debug** (the scheme's Run action).
3. Product → Run.

Debug leaves hardened runtime off so the debugger can attach. Release turns
it on, matching `script/package_release.sh`. Use Debug for day-to-day Run.

The process that launches is the DerivedData build of `MacRemote.app`, not
`/Applications/MacRemote.app`. `script/build_and_run.sh` installs into
`/Applications` and quits every running MacRemote, including one Xcode
launched. Quit one before starting the other. Both use
`~/Library/Application Support/MacRemote/`, so two copies at once share
tools, the helper, and the local server port.

Version in the Xcode app is `1.3.1` (`1`) unless the local xcconfig sets
`MARKETING_VERSION` or `CURRENT_PROJECT_VERSION`. The packaging script takes
`--version` and `--build-number` itself and does not read the Xcode project.
A universal, notarized build is still:

```bash
script/package_release.sh
```

Xcode builds the active architecture only. On this MacBook Pro that is
arm64.

## Tests

The **MacRemote** scheme's Test action runs `MacRemoteTests` (Swift Testing).
The test bundle links `MacRemoteModule`, the static library of the app
sources, and stages the same `MacRemote_MacRemote.bundle` the app loads.
Scanner fixtures stay on disk and are read from their source path.

Python tests are outside that scheme:

```bash
python3 -m unittest discover -s Tests/Python -p 'test_*.py'
```

The command-line Swift tests, with the pinned SDK, remain:

```bash
DEVELOPER_DIR=/Library/Developer/CommandLineTools \
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
swift test
```

## What the bundle contains

`MacRemote.app/Contents/Resources/` receives:

- `AppIcon.icns`, `Assets.car`
- `Favicon.ico`, `Favicon.png`
- `MacRemoteConnectorIcon.png` and the 64, 128, and 256 pixel sizes
- `LICENSE`
- `MacRemote_MacRemote.bundle`, whose resources are `default.metallib`,
  `MacRemoteWidget.html`, `ConnectedAppIcons/`, and `Skills/`

`CFBundleIconName` is `AppIcon`, so macOS uses the icon inside `Assets.car`.
`AppIcon.icns` is the flat fallback. The icon source under
`Resources/AppIcon.icon` is not copied. `Widget/test` is not copied. The
staged Info.plist carries the usage strings from both build scripts, plus
the display name, category, high-resolution flag, build configuration, and
source revision that `script/package_release.sh` adds.

The shader in the app is the committed `Shaders/default.metallib`. Editing
`Shaders/ConduitLight.metal` still goes through `script/compile_shaders.sh`,
which needs Xcode's Metal compiler, and then a rebuild. The Xcode target
does not compile the `.metal` file, so the shader in the app stays the one
the command-line build ships.

## Caveats

This project was written from the build scripts and checked on Linux. It was
not opened in Xcode, signed, or launched. Confirm the first Build & Run on
the Mac.

**macOS 27 beta and the Xcode beta.** Command Line Tools cannot compile this
package with the default macOS 27 SDK, because that SDK's SwiftUI macro
plugin ships only with full Xcode. The Xcode project uses whichever Xcode
you open it with, and that Xcode's SDK. It does not pin
`MacOSX26.5.sdk`. Deployment target is macOS 26.0. If the beta SDK rejects
a call the 26.5 SDK accepts, build with `script/build_and_run.sh`. Leaving
`SDKROOT` pointed at the Command Line Tools 26.5 SDK while the Xcode 27
compiler builds this project was not tried.

**Swift language mode.** The package is Swift 6 and does not enable
Approachable Concurrency or MainActor-by-default isolation. The project sets
those build settings off so an Xcode 26/27 template default cannot change
them. Keep new code free of `#available` and of macOS 27-only APIs
(`visibilityPriority`, `ToolbarOverflowMenu`).

**Previews.** Build & Run is the path this project supports. SwiftUI
previews on a beta SDK are outside it.

**Metal toolchain.** Build & Run copies `Shaders/default.metallib` from the
checkout. That file is already in the repository. The staging script compiles
`Shaders/*.metal` only when the metallib is missing, with the same `metal`
and `metallib` commands as `script/compile_shaders.sh`. Installing the Metal
component (`xcodebuild -downloadComponent MetalToolchain`) matters for that
fallback and for recompiling the shader on purpose.

**Linker.** The app force-loads `libMacRemoteModule.a` and does not also
link it with `-l`, so each object appears once. Tests link that library
normally. The library's entry point is `MacRemote_main`; `Xcode/MacRemoteMain.c`
is the app's `main` and calls it. A duplicate-symbol error means the
library was linked twice. An undefined `MacRemote_main` means the rename
flag did not reach the library.

**Resource bundle.** `Xcode/BundleModule.swift` is compiled only by the
Xcode library. `swift build` keeps generating its own `Bundle.module`. The
Xcode lookup looks in `Contents/Resources` first, which is where the scripts
place `MacRemote_MacRemote.bundle`.

**Nested signature.** `script/package_release.sh` signs that bundle on its
own, then signs the app with hardened runtime and a timestamp.
`script/verify_release.sh` checks that layout, a universal binary, and a
40-character source revision. An Xcode Debug app is a local run product:
one architecture, hardened runtime off, nested bundle sealed only as part
of the app signature. Use the packaging script for a build you expect that
verifier to accept.

**Shared state.** The Xcode app and the `/Applications` copy share
Application Support and the keychain items tied to the bundle identifier.
Privacy grants tied to a path (Full Disk Access, for example) apply to the
copy you granted, not automatically to the other path.
