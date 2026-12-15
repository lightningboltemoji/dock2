# Builds and release

SwiftPM builds the Swift. The Makefile builds everything SwiftPM can't and assembles the bundle by hand, without Xcode.

## Pieces

- **Two Rust static libraries**, the engine (`make engine`, `Engine/`) and the calculator (`make calc`, `Calculator/`), each wrapped as an XCFramework that `Package.swift` names as a binary target. Both are built with LTO, which leaves only their C functions and two identical symbols of std's external, so the two link into one binary. The calculator's headers sit in `include/DockCalc/`, since SwiftPM copies every XCFramework's headers into one folder and two module maps at its top collide.
- **The plugins** are one Cargo workspace built to `wasm32-unknown-unknown` (`make plugins`). Each but the SDK is assembled with its manifest as `<id>.dock2plugin`: first-party ones into `.build/plugins`, the demo into `.build/dev-plugins`, the test guest into `.build/test-plugins`.
- **The helpers** (`make helpers`): Now Playing's library and `dock2-tile`, beside the executable in `.build/helpers`, and in `Resources/Helpers` in the bundle.
- **The app icon** is `Resources/dock2.icon`, an Icon Composer document written by `Resources/icon.py` (`make icon-source`), compiled by actool. It's Inter's 2 with a platter of four tiles for its foot, and has to read at 16 px, since dock2 has no Dock tile and its icon is mostly seen small. actool is in Xcode only, so a Command Line Tools build has no icon. Every path actool gets is absolute, since it hands the work to a shared daemon that resolves relative paths against its own working directory.
- **The plates** (`Resources/Plates`) and the icon tests' fixtures need Xcode's tools too. The plates are committed. The fixtures are built into `.build/fixtures` (`make fixtures`), since their flat fallbacks make them 3 MB.
- A Command Line Tools-only install doesn't wire Swift Testing into SwiftPM's test build, so the Makefile adds the macro plugin and rpaths when it finds that install, and filters the linker's warnings about Xcode-only search paths.

## The bundle

`make app` builds `dist/Dock2.app`. Dock2 is the name people see (`CFBundleName`, `CFBundleDisplayName`, every string in the interface). The executable, the CLI, the archive, paths and identifiers stay `dock2`. One executable is the app, the CLI, `--restore` and the guard, so the guard is always the same build as the dock it watches.

- It signs inside out, since notarization wants every Mach-O signed: the helpers, then the bundle. Only `dock2-tile` has `disable-library-validation`, for other teams' Dock tile plug-ins. The app has `allow-jit` and `jit-write-allowlist`.
- It signs with the self-signed `dock2` certificate when the login keychain has it, so TCC grants survive a rebuild, where an ad-hoc signature loses them every time. Its p12 is backed up outside the repo, and a new certificate means every person grants again. It doesn't stop the Keychain asking once per build for the clipboard's key: that needs a Team ID, which only a Developer ID has. Any real identity also turns on the hardened runtime.
- **The git tag is the only version.** `make app` stamps `git describe` into the bundle's copy of `Info.plist`, never the source, whose `0.0.0` is what a tarball build is. Out of `.build`, `dock2 --version` says `dev`.
- On `$PATH`, the CLI is the bundle's executable through a link (the cask's `binary`). `Bundle.main` doesn't follow a link, and the settings, the plugins and the key store are chosen by it, so a dock2 run through a link into its own bundle first execs the real path (`Dock2Identity.bundledExecutable`).
- Archives are `ditto -c -k --keepParent`, never `zip`, which mangles symlinks, xattrs and the signature. Builds are arm64 only.

## Channels

`.github/workflows/release.yml` runs the tests, then publishes.

- A push to `main` force-moves the `tip` tag and replaces `dock2-tip.zip` on one long-lived prerelease, so its URL is a permalink. The release is edited in place rather than recreated, which would notify every watcher on every push.
- A `v*` tag, pushed by a person, is that version, published once. It bumps the `dock2` cask in the Homebrew tap with a token minted for the tap alone. `dock2@tip` pins nothing, so `main` never touches the tap.
- Every credential is in the `production` environment, which only `main` and `v*` deploy from. Without the signing secrets a release is ad-hoc. With them the job imports the certificate (the self-signed `dock2` one) into a keychain of its own and runs `make dist`. With notary credentials too it runs `make notarize`, the same path as a local one, which needs a Developer ID.
- Uninstalling through the cask gives the Mac back first: it quits dock2, which releases every takeover, then runs `dock2 --restore`.
