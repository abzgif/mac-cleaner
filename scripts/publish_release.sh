#!/usr/bin/env bash
set -e

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist 2>/dev/null || echo "1.1.0")
TAG="v${VERSION}"
REPO="abzgif/mac-cleaner"

echo "=================================================="
echo "  CleanMac ${TAG} — GitHub Release Publisher"
echo "=================================================="

# 1. Build Drag-to-Install DMG if not already built
if [ ! -f "build/CleanMac-${VERSION}.dmg" ]; then
    echo "💿 Building Drag-to-Install DMG (build/CleanMac-${VERSION}.dmg)..."
    VERSION="${VERSION}" bash scripts/create_dmg.sh || true
fi

# 2. Ensure tag exists locally, then push commit and tag to origin
if ! git rev-parse "${TAG}" >/dev/null 2>&1; then
    echo "🏷️  Creating git tag '${TAG}'..."
    git tag -a "${TAG}" -m "CleanMac ${TAG}"
fi

echo "🚀 Pushing 'main' branch and tag '${TAG}' to GitHub..."
git push origin main
git push origin "${TAG}" --force

# 3. Create GitHub Release via gh CLI or GitHub REST API
if command -v gh >/dev/null 2>&1; then
    ASSETS=("build/CleanMac-${VERSION}.zip" "build/CleanMac.zip")
    if [ -f "build/CleanMac-${VERSION}.dmg" ]; then
        ASSETS+=("build/CleanMac-${VERSION}.dmg")
    fi
    gh release create "${TAG}" "${ASSETS[@]}" \
        --title "CleanMac ${TAG}" \
        --notes-file - <<EOF
## What's New in CleanMac ${TAG}

- **Accurate APFS Physical Disk Sizing (\`DiskSizingEngine\`)**: Rebuilt sizing on POSIX \`fts_open\` using allocated disk blocks (\`st_blocks * 512\`), descending into \`.app\`/\`.framework\` packages and hidden files, deduplicating hardlinks, ignoring iCloud dataless placeholders, and surfacing TCC-locked containers instead of \`Zero kB\`.
- **Complete App Uninstaller with Group Containers**: Discovers \`~/Library/Group Containers\` (with Apple Team ID & \`group.\` prefix matching for apps like Telegram), \`HTTPStorages\`, \`WebKit\`, \`Logs\`, \`Application Scripts\`, \`Cookies\`, and \`LaunchAgents\`, grouped cleanly in the inspector.
- **Real Temp & Sandboxed Cache Discovery**: Added \`TempFilesScanner\` (\`\$TMPDIR\`, \`DARWIN_USER_CACHE_DIR\`, stale user-owned \`/tmp\`), sandboxed container caches, all Chromium browser profiles, Safari container caches, and Flutter/Xcode developer caches.
- **Rate-Limit-Free GitHub Updater (Fixes 403)**: Checks GitHub's rate-limit-free \`releases.atom\` feed and \`/releases/latest\` redirect first so update checks never fail with HTTP 403.
- **Actual App Icon & Minimal Neutral UI Redesign**: Replaced the placeholder sidebar icon with the real CleanMac app logo and refined Smart Clean, Applications, Storage Explorer, and Settings with a clean neutral macOS interface.
EOF
    echo "🎉 GitHub Release ${TAG} published successfully!"
    exit 0
fi

TOKEN="${GITHUB_TOKEN:-$(printf "protocol=https\nhost=github.com\n\n" | git credential fill 2>/dev/null | sed -n 's/^password=//p')}"
if [ -z "$TOKEN" ]; then
    echo "ℹ️ To publish the GitHub Release assets via API, run:"
    echo "   GITHUB_TOKEN=your_token ./scripts/publish_release.sh"
    exit 0
fi

NOTES="## What's New in CleanMac ${TAG}\n\n- **Accurate APFS Physical Disk Sizing (DiskSizingEngine)**: Rebuilt sizing on POSIX fts_open using allocated disk blocks, descending into packages and hidden files, deduplicating hardlinks, and surfacing TCC-locked containers instead of Zero kB.\n- **Complete App Uninstaller with Group Containers**: Discovers Group Containers (with Apple Team ID & group. prefix matching for apps like Telegram), HTTPStorages, WebKit, Logs, Application Scripts, Cookies, and LaunchAgents.\n- **Real Temp & Sandboxed Cache Discovery**: Added TempFilesScanner, sandboxed container caches, all Chromium browser profiles, Safari container caches, and Flutter/Xcode developer caches.\n- **Rate-Limit-Free GitHub Updater (Fixes 403)**: Uses GitHub's rate-limit-free releases.atom feed and /releases/latest redirect first so update checks never fail with HTTP 403.\n- **Actual App Icon & Minimal Neutral UI Redesign**: Replaced the placeholder sidebar icon with the real CleanMac app logo and refined the full macOS interface."

PAYLOAD=$(cat <<EOF
{
  "tag_name": "${TAG}",
  "target_commitish": "main",
  "name": "CleanMac ${TAG}",
  "body": "${NOTES}",
  "draft": false,
  "prerelease": false
}
EOF
)

RESPONSE=$(curl -sS -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer ${TOKEN}" \
  "https://api.github.com/repos/${REPO}/releases" \
  -d "${PAYLOAD}")

RELEASE_ID=$(echo "$RESPONSE" | sed -n 's/.*"id": \([0-9]*\).*/\1/p' | head -n 1)
HTML_URL=$(echo "$RESPONSE" | sed -n 's/.*"html_url": "\([^"]*\)".*/\1/p' | head -n 1)

if [ -n "$RELEASE_ID" ]; then
    for FILE in "build/CleanMac-${VERSION}.zip" "build/CleanMac.zip" "build/CleanMac-${VERSION}.dmg"; do
        if [ -f "$FILE" ]; then
            FILENAME=$(basename "$FILE")
            echo "⬆️ Uploading ${FILENAME}..."
            curl -sS -X POST \
              -H "Accept: application/vnd.github+json" \
              -H "Authorization: Bearer ${TOKEN}" \
              -H "Content-Type: application/octet-stream" \
              --data-binary @"$FILE" \
              "https://uploads.github.com/repos/${REPO}/releases/${RELEASE_ID}/assets?name=${FILENAME}" >/dev/null
        fi
    done
    echo "🎉 Release published at: ${HTML_URL}"
fi
