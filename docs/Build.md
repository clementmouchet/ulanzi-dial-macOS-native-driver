# Build and test Dial OSS

## Build and run locally

Install the Xcode Command Line Tools on macOS. Run the following command from the repository root to build separate native apps for Apple silicon and Intel Macs. Both target macOS 15 or later.

```sh
./scripts/build.sh
```

| Mac | App | Build only this variant |
| --- | --- | --- |
| Apple silicon | `build/apple-silicon/Dial OSS.app` | `./scripts/build.sh app apple-silicon` |
| Intel | `build/intel/Dial OSS.app` | `./scripts/build.sh app intel` |

Open the app for your Mac. Settings starts the driver at `Contents/Library/LoginItems/Dial OSS Driver.app` inside the app bundle. To use launch at login, move the app to Applications before opening it. [Pairing and permissions](UserGuide.md#pair-and-grant-access)

The build uses ad hoc signing by default. To sign with a Developer ID Application identity from your keychain, set `SIGN_IDENTITY` to that identity when running `build.sh`. Replacing an ad hoc build can require a fresh Accessibility grant. Builds with the macOS 26 SDK or newer can use Liquid Glass controls on macOS 26 and later.

### Try Settings with sample mappings

Preview uses a simulated connection and keeps mapping edits in memory. This command opens the Apple silicon build. Use `intel` in the path on an Intel Mac.

```sh
open -n "build/apple-silicon/Dial OSS.app" --args --preview
```

## Build disk images and the website

Build both apps, package them with the included `hdiutil` script, then stage the website.

```sh
./scripts/build.sh
./scripts/package-dmg.sh "build/apple-silicon/Dial OSS.app" "build/distribution/Dial OSS (Apple silicon).dmg"
./scripts/package-dmg.sh "build/intel/Dial OSS.app" "build/distribution/Dial OSS (Intel).dmg"
./scripts/build-site.sh
```

The website builds to `build/site/` and links to the architecture-specific disk images it finds in `build/distribution/`. You can pass different output and distribution directories to `build-site.sh` in that order.

GitHub Actions uploads **Dial-OSS-Apple-silicon**, **Dial-OSS-Intel**, and **Dial-OSS-Website** as artifacts. Successful **Build macOS** runs on `main` in the official repository automatically publish the site and both installers to GitHub Pages. [Build workflow](../.github/workflows/build-macos.yml)

## Dial artwork

The app bundles the [D100H diagram](../Resources/D100H.svg). Its `button-labels` group contains the English labels, which you can hide for an unlabelled illustration.

| Icon | Full device | Dial only |
| --- | --- | --- |
| App | [AppIcon.svg](../Resources/AppIcon.svg) | [AppIconDial.svg](../Resources/AppIconDial.svg) |
| Menu bar | [MenuBarIcon.svg](../Resources/MenuBarIcon.svg) | [MenuBarIconDial.svg](../Resources/MenuBarIconDial.svg) |

Keep these standalone SVGs in sync with the [interactive diagram](../Sources/DialApp/Mappings/DeviceDiagram.swift), [app icon drawing script](../scripts/draw-app-icon.swift) and [menu bar drawing code](../Sources/DialApp/Application/D100HMenuBarIcon.swift). Running `swift scripts/draw-app-icon.swift` regenerates the two ICNS files and a PNG preview without changing the SVGs.

## Refresh screenshots and bundled Help

Run `./scripts/capture-screenshots.sh` on macOS to refresh the seven PNGs in `site/images/` used by the website and bundled Help. To save a separate preview, pass an output directory such as `./scripts/capture-screenshots.sh --all build/screenshot-preview`.

The default renderer uses standard macOS controls and runs in CI. Pass `--native` to capture sample windows with system Liquid Glass on macOS 26 or later with the macOS 26 SDK or newer. Native capture requires a desktop session on a Retina display and Screen Recording access for the terminal.

To preview the seven PNGs through GitHub Actions, run **Build macOS** with `refresh_screenshots` enabled and download **Dial-OSS-Screenshots**. Website and app builds use the committed images.

The website guide and bundled English Help share an HTML source. Build the site to review the HTML and rebuild the app to package and index the offline Help book. [Guide source](../site/guide.html)

## Localize Dial OSS

Copy `Resources/Localizations/en.lproj` to a directory for the new language, such as `Resources/Localizations/fr.lproj`. Translate the values in `Localizable.strings`, `InfoPlist.strings`, and `DriverInfoPlist.strings`, and adapt the plural forms in `Localizable.stringsdict`. Keep the keys and placeholder types such as `%@` and `%lld`. Positional placeholders such as `%2$@` can change the order. [English localization](../Resources/Localizations/en.lproj)

The build includes these translations in Settings and the background driver. To translate offline Help, copy `site/guide.html` into your language’s localization directory as `guide.html`, then update its `lang` attribute and content. The build indexes the translated guide and shares the English guide’s stylesheet and images.

Use localizable SwiftUI labels or `String(localized:)` for new interface text. Run `./scripts/update-localizations.sh` on macOS with the Xcode Command Line Tools and Python 3 to regenerate the English string table. Pass `--check` to compare the table with the Swift sources.

## Run automated tests

Run `./scripts/build.sh test` on macOS. The suites group named cases by feature and keep import fixtures alongside their suites. They use sample reports and callback-based output checks that require no connected device or system input. [Test suites](../Tests/)

Run `./scripts/build.sh test --coverage` to write `summary.txt` and `coverage.lcov` under `build/coverage/`. The reports cover production sources linked into the test executables. GitHub Actions collects them as **Dial-OSS-Test-Coverage** on its Apple silicon build.

On a supported Mac, use `./scripts/compare-assistants.sh` to compare Dial OSS and Shuttle OSS on the same synthetic Apple Intelligence scenarios. [Assistant comparison setup](../Tests/AssistantComparison/README.md)

## Test connected devices

Use a physical D100H to check the controls and output in other apps. Test Bluetooth on either model and repeat the checks over USB on a Dual-Mode dial with a data cable. [Connect the dial and grant access](UserGuide.md#pair-and-grant-access)

1. Check the connection in **Driver Settings… → Ulanzi D100H** and the battery display when available. Try all seven buttons, **Dial Click**, **Turn Counterclockwise**, **Turn Clockwise**, **Press and Turn Counterclockwise**, and **Press and Turn Clockwise**. Confirm that each input highlights the corresponding control.
2. Focus a scrollable document. Verify that ordinary rotation scrolls as assigned. Assign a shortcut to one button and confirm it fires once and suppresses the button’s factory action.
3. Assign a different shortcut in an application profile. Switch between that application and another to verify the override and fallback.
4. Let the device sleep and wake it. On Bluetooth, switch away from the Mac’s pairing slot and back. Confirm the driver reconnects and resumes mappings.
5. Set both turn directions to **Smooth Scroll** and check that motion stops after the last detent. Hold a button assigned to repeat or send modifiers, then release it and confirm output stops.
6. Assign a two-group macro, run it twice, and confirm one group runs each time. Switch apps during a delayed macro and check that pending steps stop.
7. Record a combination of two buttons and a combination of a held button and a dial turn. Assign different actions and test them in another app. Check that the individual button mappings run only when those controls are used alone.
8. Close Settings and repeat a mapping in another app. Choose **Quit Driver** and check that the dial returns to its factory behavior. Reopen Dial OSS to restart the driver.
9. In Driver Settings, try **Haptic feedback** set to **On** and **Off**. Check each setting during ordinary turns and in Virtual Shuttle. With Virtual Shuttle active, drag the overlay and check that it reopens in the saved location.
   - Choose **Virtual Shuttle Only** and **Click Dial to Toggle**. Check that ordinary turns feel smooth, detents stay on as you cross Center, and turns feel smooth again after exit. Toggle rapidly and verify that the detents match the final mode.
   - Disconnect while the shuttle is active. Reconnect and verify that ordinary turns feel smooth and entering the shuttle restores detents. Try a side button and **Press and Turn Dial**. Check release and idle timeout, and note how the first step feels when entering or leaving the shuttle.
10. In **Driver Settings… → Ulanzi D100H**, record the original **Standby timer** and **Sleep timer** values. Set distinct intervals, then try **Off** on each timer separately. After each change, check that the dial confirms the selected value and the other timer stays unchanged. Reconnect, verify both values, then restore the original settings.
11. On a Dual-Mode dial paired over Bluetooth, plug in a USB data cable while the driver is running. Confirm that **Connection** shows USB and that each press fires once. Unplug while holding a repeating button and verify that the repeat stops. Check that Bluetooth resumes and that each press still fires once. On a Standard dial, confirm that charging leaves Bluetooth active.
