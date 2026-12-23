#!/bin/bash
set -euo pipefail

usage() {
    printf 'Usage: %s [app [apple-silicon|intel]|test [--coverage]]\n' "$0" >&2
    exit 2
}

command="${1:-app}"
coverage=false
case "$command" in
    app)
        [[ $# -le 2 ]] || usage
        case "${2-}" in
            "") variants=(apple-silicon intel) ;;
            apple-silicon|intel) variants=("$2") ;;
            *) usage ;;
        esac
        ;;
    test)
        if [[ $# -eq 2 && "$2" == --coverage ]]; then
            coverage=true
        else
            [[ $# -eq 1 ]] || usage
        fi
        ;;
    *) usage ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd -P)"
output="$root/build"
mkdir -p "$output"
work="$(mktemp -d "$output/.compile.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

plist="$root/Resources/Info.plist"
deployment_target="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
swiftc="$(xcrun --find swiftc)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
common=(-sdk "$sdk" -module-cache-path "$output/.module-cache")

source "$root/scripts/source-files.sh"

if [[ "$command" == test ]]; then
    source "$root/scripts/test-coverage.sh"
    if "$coverage"; then prepare_test_coverage; fi

    test_target="$(uname -m)-apple-macosx$deployment_target"
    suites=()
    compile_test() {
        local suite="$1"
        shift
        "$swiftc" "${common[@]}" -target "$test_target" \
            "$@" "$root/Tests/TestSupport.swift" "$root/Tests/$suite/"*.swift -o "$work/$suite"
        suites+=("$suite")
    }

    test_shared_sources=("$root/Sources/DialCore/D100HProtocol.swift" "$root/Sources/DialCore/D100HStatus.swift"
        "${shared_sources[@]}")
    compile_test DialCoreTests "${core_sources[@]}" "$root"/Sources/DialDriver/Device/{D100HUSB,D100HDiscovery}.swift
    compile_test DialMacroTests "${test_shared_sources[@]}" "$root/Sources/DialDriver/Output/MacroRunner.swift"
    compile_test DialSettingsFilesTests "${test_shared_sources[@]}"
    compile_test DialStudioPresetTests "${test_shared_sources[@]}" \
        "$root/Sources/DialApp/SettingsFiles/UlanziPresetArchive.swift" \
        "$root/Sources/DialApp/SettingsFiles/UlanziStudioPreset.swift"
    compile_test DialShuttleImportTests "${test_shared_sources[@]}" \
        "$root/Sources/DialApp/SettingsFiles/ShuttleSettingsBackup.swift" \
        "$root/Sources/DialApp/SettingsFiles/ShuttleSettingsImport.swift" \
        "$root/Sources/DialApp/SettingsFiles/ShuttleImportFocus.swift"
    compile_test DialButtonGestureTests "${test_shared_sources[@]}" "$root/Sources/DialDriver/Runtime/ButtonGestureRecognizer.swift"
    compile_test DialButtonCombinationTests "${test_shared_sources[@]}" \
        "$root"/Sources/DialDriver/Runtime/{ButtonCombinationRecognizer,ButtonCombinationCapture,ButtonGestureRecognizer}.swift
    compile_test DialVirtualShuttleTests "${test_shared_sources[@]}"
    compile_test DialVirtualShuttleRuntimeTests "${test_shared_sources[@]}" "$root/Sources/DialCore/DetentScrollMotion.swift" \
        "$root/Sources/DialDriver/Output/VirtualShuttleScrollMotion.swift" \
        "$root/Sources/DialDriver/Runtime/VirtualShuttleSession.swift"
    compile_test DialProfileTests "${test_shared_sources[@]}" \
        "$root/Sources/DialDriver/Runtime/RuntimeMappings.swift" \
        "$root"/Sources/DialApp/Mappings/{ProfileSidebarSelection,DiagramPreview}.swift
    compile_test DialPresetEditTests "${test_shared_sources[@]}" \
        "$root"/Sources/DialApp/SettingsFiles/{PresetEditTransaction,AssistantRequestSyntax,DialIntelligencePlanner,DialAssistantSpecialists,DialAssistantSpecialistModel,DialRequestGrounding}.swift
    compile_test DialMCPTests "${test_shared_sources[@]}" "${mcp_library_sources[@]}"
    compile_test DialSettingsHistoryTests "$root/Sources/DialApp/Application/SettingsHistory.swift"
    compile_test DialDriverSettingsTests "${test_shared_sources[@]}" "$root/Sources/DialDriver/Runtime/SettingsHotKey.swift"
    compile_test DialOutputTests "${test_shared_sources[@]}" "$root/Sources/DialCore/DetentScrollMotion.swift" \
        "$root"/Sources/DialDriver/Output/{ButtonHold,DesktopSystemControls,SmoothScroller}.swift

    result=0
    for suite in "${suites[@]}"; do
        run_test_suite "$suite" || result=1
    done
    if "$coverage"; then write_test_coverage || result=1; fi
    exit "$result"
fi

name='Dial OSS.app'
driver_path='Contents/Library/LoginItems/Dial OSS Driver.app'
template="$work/template/$name"
driver_template="$template/$driver_path"
mkdir -p "$template/Contents/MacOS" "$template/Contents/Resources"
mkdir -p "$driver_template/Contents/MacOS" "$driver_template/Contents/Resources"
cp "$plist" "$template/Contents/Info.plist"
cp "$root/Resources/DriverInfo.plist" "$driver_template/Contents/Info.plist"
executable_name="$(plutil -extract CFBundleExecutable raw "$plist")"
driver_executable_name="$(plutil -extract CFBundleExecutable raw "$driver_template/Contents/Info.plist")"
driver_target="$(plutil -extract LSMinimumSystemVersion raw "$driver_template/Contents/Info.plist")"
if [[ "$driver_target" != "$deployment_target" ]]; then
    printf 'Settings and the bundled driver must support the same minimum macOS version.\n' >&2
    exit 1
fi

cp "$root/Resources/AppIcon.icns" "$root/Resources/AppIconDial.icns" \
    "$root/Resources/D100H.svg" "$template/Contents/Resources/"
cp "$root/Resources/AppIconDial.icns" "$driver_template/Contents/Resources/"
plutil -insert CFBundleIconFile -string AppIconDial "$template/Contents/Info.plist"
if [[ -f "$root/LICENSE" ]]; then
    cp "$root/LICENSE" "$template/Contents/Resources/"
fi
ditto "$root/Resources/AgentSkills" "$template/Contents/Resources/AgentSkills"

help_contents="$template/Contents/Resources/DialOSS.help/Contents"
help_pages="$help_contents/Resources/en.lproj"
"$root/scripts/build-site.sh" "$help_pages" "$work/no-download" >/dev/null
rm -f "$help_pages/.nojekyll"
cp "$root/Resources/HelpInfo.plist" "$help_contents/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
    version="$(plutil -extract "$key" raw "$template/Contents/Info.plist")"
    plutil -insert "$key" -string "$version" "$help_contents/Info.plist"
    plutil -insert "$key" -string "$version" "$driver_template/Contents/Info.plist"
done
for localization in "$root/Resources/Localizations/"*.lproj; do
    [[ -d "$localization" ]] || continue
    locale_dir="${localization##*/}"
    app_locale="$template/Contents/Resources/$locale_dir"
    driver_locale="$driver_template/Contents/Resources/$locale_dir"
    mkdir -p "$app_locale" "$driver_locale"
    for table in "$localization/"*.strings "$localization/"*.stringsdict; do
        [[ -f "$table" ]] || continue
        plutil -lint "$table" >/dev/null
        case "${table##*/}" in
            InfoPlist.strings) cp "$table" "$app_locale/InfoPlist.strings" ;;
            DriverInfoPlist.strings) cp "$table" "$driver_locale/InfoPlist.strings" ;;
            *) cp "$table" "$app_locale/"; cp "$table" "$driver_locale/" ;;
        esac
    done
    if [[ "$locale_dir" != en.lproj && -f "$localization/guide.html" ]]; then
        translated_help="$help_contents/Resources/$locale_dir"
        mkdir -p "$translated_help"
        cp "$localization/guide.html" "$translated_help/"
        for asset in site.css index.html dial-preview.js images; do
            ln -s "../en.lproj/$asset" "$translated_help/$asset"
        done
    fi
done
for help_locale in "$help_contents/Resources/"*.lproj; do
    locale="${help_locale##*/}"
    locale="${locale%.lproj}"
    index_options=(-I corespotlight -C -a -l "$locale")
    case "${locale%%-*}" in
        en|es|de|fr|sv|hu|it) index_options+=(-s "${locale%%-*}") ;;
    esac
    /usr/bin/hiutil "${index_options[@]}" -f "$help_locale/DialOSS.cshelpindex" "$help_locale"
done

sign_identity="${SIGN_IDENTITY:--}"
sign_options=(--force --sign "$sign_identity")
if [[ "$sign_identity" != - ]]; then
    sign_options+=(--options runtime --timestamp)
    driver_sign_options=("${sign_options[@]}" --entitlements "$root/Resources/Driver.entitlements")
else
    driver_sign_options=("${sign_options[@]}")
fi

build_binary() {
    local executable="$1" arch="$2"
    shift 2
    local module="${executable##*/}"
    "$swiftc" "${common[@]}" -target "$arch-apple-macosx$deployment_target" \
        -O -whole-module-optimization -module-name "${module//-/_}" \
        -Xlinker -platform_version -Xlinker macos -Xlinker "$deployment_target" -Xlinker "$sdk_version" \
        "$@" -o "$executable"

    local built_arch built_target
    built_arch="$(xcrun lipo -archs "$executable")"
    if [[ "$built_arch" != "$arch" ]]; then
        printf 'Expected only %s code in %s, found %s.\n' "$arch" "${executable##*/}" "$built_arch" >&2
        exit 1
    fi
    built_target="$(xcrun vtool -arch "$arch" -show-build "$executable" | awk '$1 == "minos" {print $2}')"
    if [[ "$built_target" != "$deployment_target" ]]; then
        printf 'Expected %s to target macOS %s, found %s.\n' "${executable##*/}" "$deployment_target" "$built_target" >&2
        exit 1
    fi
}

for variant in "${variants[@]}"; do
    case "$variant" in
        apple-silicon) arch=arm64 ;;
        intel) arch=x86_64 ;;
    esac
    bundle="$work/$variant/$name"
    driver_bundle="$bundle/$driver_path"
    ditto "$template" "$bundle"
    build_binary "$bundle/Contents/MacOS/$executable_name" "$arch" "${settings_sources[@]}"
    build_binary "$driver_bundle/Contents/MacOS/$driver_executable_name" "$arch" "${driver_sources[@]}"
    build_binary "$bundle/Contents/MacOS/dial-oss-mcp" "$arch" "${mcp_sources[@]}"
    build_binary "$bundle/Contents/MacOS/dial-oss-agent" "$arch" "${agent_sources[@]}"
    codesign "${driver_sign_options[@]}" "$driver_bundle"
    codesign "${sign_options[@]}" "$bundle/Contents/MacOS/dial-oss-mcp" "$bundle/Contents/MacOS/dial-oss-agent"
    codesign "${sign_options[@]}" "$bundle"
    codesign --verify --deep --strict --all-architectures "$bundle"
done

for variant in "${variants[@]}"; do
    destination="$output/$variant"
    mkdir -p "$destination"
    rm -rf "$destination/$name"
    mv "$work/$variant/$name" "$destination/$name"
    printf '%s\n' "$destination/$name"
done
