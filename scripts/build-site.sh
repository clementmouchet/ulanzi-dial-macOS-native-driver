#!/bin/bash
set -euo pipefail

if [[ "$#" -gt 2 ]]; then
    printf 'Usage: %s [output-directory] [distribution-directory]\n' "$0" >&2
    exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-$root/build/site}"
distribution="${2:-$root/build/distribution}"
apple_silicon_dmg="$distribution/Dial OSS (Apple silicon).dmg"
intel_dmg="$distribution/Dial OSS (Intel).dmg"
apple_silicon_download="downloads/dial-oss-apple-silicon.dmg"
intel_download="downloads/dial-oss-intel.dmg"

mkdir -p "$output/images"
cp "$root/site/guide.html" "$root/site/site.css" "$root/site/dial-preview.js" "$output/"
cp -L "$root/site/images/dial-oss-icon.svg" "$output/images/"
cp "$root/site/images/"dial-oss-{settings,macros,combinations,virtual-shuttle,shuttle-import,profile-preview,apple-intelligence}.png "$output/images/"
: > "$output/.nojekyll"

rm -f "$output/downloads/dial-oss.dmg"

stage_download() {
    local image="$1"
    local download="$2"
    if [[ -s "$image" ]]; then
        mkdir -p "$output/downloads" || return
        cp "$image" "$output/$download" || return
        printf '1'
    else
        rm -f "$output/$download" || return
        printf '0'
    fi
}

has_apple_silicon="$(stage_download "$apple_silicon_dmg" "$apple_silicon_download")"
has_intel="$(stage_download "$intel_dmg" "$intel_download")"

awk -v apple="$has_apple_silicon" -v intel="$has_intel" \
    -v apple_download="$apple_silicon_download" -v intel_download="$intel_download" '
    /data-source-build/ && (apple || intel) {
        if (apple) {
            printf "          <a class=\"button primary\" href=\"%s\" download=\"Dial OSS (Apple silicon).dmg\">Download for Apple silicon</a>\n", apple_download
        }
        if (intel) {
            printf "          <a class=\"button primary\" href=\"%s\" download=\"Dial OSS (Intel).dmg\">Download for Intel</a>\n", intel_download
        }
        next
    }
    { print }
' "$root/site/index.html" > "$output/index.html"

printf '%s\n' "$output"
