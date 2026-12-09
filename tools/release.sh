#!/bin/bash
# Builds Spider Buddy.app, wraps it in a .dmg, writes the Sparkle appcast,
# and publishes a GitHub release.
#
#   tools/release.sh                     # package build/SpiderBuddy-<VERSION>.dmg + build/appcast.xml
#   tools/release.sh --publish           # ...create the GitHub release with the .dmg,
#                                        # then put the appcast on GitHub Pages
#   NOTES=notes.md tools/release.sh --publish   # the same, with a "What's new"
#   tools/release.sh --appcast           # rewrite and re-publish the appcast of the
#                                        # current VERSION's release, after its notes
#                                        # were edited (gh release edit --notes)
#
# The version comes from the VERSION file at the repo root; bump it first.
# The tag is always "v<VERSION>".
#
# The app finds updates through the appcast GitHub Pages serves from the
# repo's gh-pages branch (https://ephemerill.github.io/spider-buddy/appcast.xml,
# SUFeedURL in build.sh). Publishing commits the new appcast.xml straight to
# that branch through the GitHub API; the local checkout is not touched. Pages
# serves it within ~10 minutes (a build, then its cache). The appcast goes up only after the .dmg
# it points at is on the release. The .dmg and
# the appcast are signed with the Sparkle EdDSA key in this Mac's keychain
# (made once with build/Sparkle/bin/generate_keys); SPARKLE_KEY_FILE=<file>
# uses an exported copy instead. Lose that key and installed copies can never
# be updated again, so keep a backup (generate_keys -x <file>).
#
# The release notes shown in the update window are the release's notes up to
# the "<!-- install -->" marker; the install instructions after it are for
# people downloading by hand. Versions before 0.8.0 update themselves by
# fetching the release's .dmg, so there must only be one .dmg attached.
#
# The app and the .dmg are signed with the "Developer ID Application"
# certificate in this Mac's keychain that expires last (SIGN_IDENTITY=<name or SHA-1> picks another),
# notarized by Apple with the notarytool credentials stored under the
# keychain profile "spider-notary" (NOTARY_PROFILE=<name> for another), and
# stapled, so they open without Gatekeeper warnings, even offline. Made once with:
#   xcrun notarytool store-credentials spider-notary \
#     --apple-id <Apple ID> --team-id 86L5N846P4
# (it asks for an app-specific password from account.apple.com).
# UNSIGNED=1 skips all of that and signs ad hoc, as releases before 0.9 were.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
NAME="Spider Buddy"
APP="$NAME.app"
DMG="build/SpiderBuddy-$VERSION.dmg"
APPCAST="build/appcast.xml"
VOL="$NAME $VERSION"
REPO="Ephemerill/spider-buddy"
MODE="${1:-}"
MARKER="<!-- install -->"

SPARKLE_BIN="$(tools/sparkle.sh)/bin"
KEY_ARGS=()
[ -n "${SPARKLE_KEY_FILE:-}" ] && KEY_ARGS=(--ed-key-file "$SPARKLE_KEY_FILE")

NOTARY_PROFILE="${NOTARY_PROFILE:-spider-notary}"
SIGNED=1
[ "${UNSIGNED:-}" = "1" ] && SIGNED=""

need_gh() {
  command -v gh >/dev/null || { echo "gh is not installed: brew install gh"; exit 1; }
}

# Sends $1 (a .zip or .dmg) to Apple's notary service and waits for its
# verdict; if it is not accepted, prints Apple's log of what was wrong.
notarize() {
  local file="$1" out id status
  echo "==> Notarizing $(basename "$file") (usually a few minutes)"
  out="$(mktemp)"
  xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" \
    --wait --output-format json > "$out" || true
  id="$(plutil -extract id raw -o - "$out" 2>/dev/null || true)"
  status="$(plutil -extract status raw -o - "$out" 2>/dev/null || true)"
  rm -f "$out"
  if [ "$status" != "Accepted" ]; then
    echo "    Notarization ${status:-failed} ${id:+(submission $id)}"
    [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE"
    exit 1
  fi
  echo "    Accepted ($id)"
}

# The appcast for this version's .dmg, with $1 (markdown) as its notes.
write_appcast() {
  local notes="$1" sig archs hw="" description=""
  sig="$("$SPARKLE_BIN/sign_update" ${KEY_ARGS[@]+"${KEY_ARGS[@]}"} "$DMG")"
  case "$sig" in *sparkle:edSignature=*) ;; *) echo "sign_update failed: $sig"; exit 1 ;; esac
  archs="$(lipo -archs "$APP/Contents/MacOS/DesktopSpider")"
  [ "$archs" = "arm64" ] && hw="
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>"
  if [ -n "$notes" ]; then
    # CDATA can't hold "]]>"; split it across two sections.
    description="
      <description sparkle:format=\"markdown\"><![CDATA[${notes//]]>/]]]]><![CDATA[>}]]></description>"
  fi
  cat > "$APPCAST" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$NAME</title>
    <link>https://github.com/$REPO/releases</link>
    <item>
      <title>$NAME $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>$hw
      <sparkle:fullReleaseNotesLink>https://github.com/$REPO/releases/tag/$TAG</sparkle:fullReleaseNotesLink>$description
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/$(basename "$DMG")" type="application/octet-stream" $sig/>
    </item>
  </channel>
</rss>
XML
  # Signs the feed itself (the app requires it: SURequireSignedFeed).
  "$SPARKLE_BIN/sign_update" ${KEY_ARGS[@]+"${KEY_ARGS[@]}"} --disable-signing-warning "$APPCAST" >/dev/null
  "$SPARKLE_BIN/sign_update" ${KEY_ARGS[@]+"${KEY_ARGS[@]}"} --verify "$APPCAST" >/dev/null || {
    echo "The appcast's signature does not verify"; exit 1; }
  echo "    $APPCAST"
}

# Commits build/appcast.xml to the gh-pages branch, which Pages serves.
publish_appcast() {
  local path="repos/$REPO/contents/appcast.xml" sha
  sha="$(gh api "$path?ref=gh-pages" --jq .sha 2>/dev/null || true)"
  echo "==> Publishing the appcast to GitHub Pages"
  gh api -X PUT "$path" --silent \
    -f message="Appcast for $NAME $VERSION" \
    -f branch=gh-pages \
    -f content="$(base64 -i "$APPCAST" | tr -d '\n')" \
    ${sha:+-f sha="$sha"}
  echo "    https://ephemerill.github.io/spider-buddy/appcast.xml (apps see it within ~10 minutes)"
}

if [ "$MODE" = "--appcast" ]; then
  need_gh
  body="$(gh release view "$TAG" -R "$REPO" --json body -q .body)"
  # Always sign the published asset itself; a local .dmg may be a different build.
  fetched="$(mktemp -d)"
  trap 'rm -rf "$fetched"' EXIT
  echo "==> Fetching $(basename "$DMG") from the release"
  gh release download "$TAG" -R "$REPO" -p "$(basename "$DMG")" -D "$fetched"
  DMG="$fetched/$(basename "$DMG")"
  [ -d "$APP" ] || { echo "$APP is missing (needed for its architectures); run tools/release.sh first"; exit 1; }
  echo "==> Writing the appcast for $TAG"
  write_appcast "${body%%"$MARKER"*}"
  publish_appcast
  exit 0
fi

if [ -n "$SIGNED" ]; then
  if [ -z "${SIGN_IDENTITY:-}" ]; then
    # The valid "Developer ID Application" certificate that expires last,
    # named by its SHA-1: a renewed certificate and the one it replaces
    # share a name, which codesign refuses as ambiguous while both are valid.
    SIGN_IDENTITY="" best=0
    for hash in $(security find-identity -v -p codesigning |
        sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*"$/\1/p'); do
      end="$(security find-certificate -a -Z -p -c "Developer ID Application" |
        awk -v h="$hash" '/^SHA-1 hash:/ { on = ($3 == h) }
          on && /BEGIN CERT/ { p = 1 } on && p { print } /END CERT/ { p = 0 }' |
        openssl x509 -noout -enddate | sed 's/^notAfter=//')"
      end="$(date -j -f "%b %d %T %Y %Z" "$end" +%s)"
      if [ "$end" -gt "$best" ]; then best="$end"; SIGN_IDENTITY="$hash"; fi
    done
    if [ -n "$SIGN_IDENTITY" ]; then
      echo "==> Developer ID certificate $SIGN_IDENTITY (valid until $(date -r "$best" +%Y-%m-%d))"
    fi
  fi
  [ -n "$SIGN_IDENTITY" ] || {
    echo "No \"Developer ID Application\" certificate in the keychain (UNSIGNED=1 releases without one)"; exit 1; }
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 || {
    echo "No notarytool credentials under \"$NOTARY_PROFILE\"; see the top of this script"; exit 1; }
  export SIGN_IDENTITY
fi

APP_NAME="$NAME" ./build.sh release

if [ -n "$SIGNED" ]; then
  # The app is notarized and stapled on its own first, so the copy people
  # drag out of the .dmg (and the one Sparkle installs) carries its ticket.
  ZIP="build/SpiderBuddy-$VERSION-notarize.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  rm -f "$ZIP"
  xcrun stapler staple -q "$APP"
fi

echo "==> Packaging $DMG"
tools/dmg.sh "$APP" "$DMG" "$VOL"

if [ -n "$SIGNED" ]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
  notarize "$DMG"
  xcrun stapler staple -q "$DMG"
  spctl --assess --type open --context context:primary-signature "$DMG" || {
    echo "Gatekeeper does not accept $DMG"; exit 1; }
  spctl --assess --type execute "$APP" || { echo "Gatekeeper does not accept $APP"; exit 1; }
fi
echo "    $(du -h "$DMG" | cut -f1)  $DMG"

NOTES_TEXT=""
[ -n "${NOTES:-}" ] && NOTES_TEXT="$(cat "$NOTES")"

echo "==> Writing the appcast"
write_appcast "$NOTES_TEXT"

if [ "$MODE" != "--publish" ]; then
  echo "==> Not publishing (pass --publish to create the GitHub release)"
  exit 0
fi

need_gh

if [ -n "$SIGNED" ]; then
  FIRST_LAUNCH="It is signed and notarized by Apple, so it opens like any other app."
else
  FIRST_LAUNCH="The first launch needs the usual step for an unsigned app: right-click Spider Buddy → Open, or allow it under System Settings → Privacy & Security."
fi
INSTALL="$MARKER
Download the .dmg, open it, and drag Spider Buddy to Applications.

$FIRST_LAUNCH After that it keeps itself up to date: it looks for new versions once a day, and **Check for Updates** in the panel's App page looks straight away."

if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  echo "==> Release $TAG exists; replacing its .dmg"
  if [ -z "$NOTES_TEXT" ]; then
    # Keep the notes it already has in the update window.
    body="$(gh release view "$TAG" -R "$REPO" --json body -q .body)"
    write_appcast "${body%%"$MARKER"*}"
  fi
  gh release upload "$TAG" "$DMG" --clobber -R "$REPO"
  # New notes go on the release page too, so it matches the appcast.
  [ -z "$NOTES_TEXT" ] || gh release edit "$TAG" -R "$REPO" --notes "$NOTES_TEXT

$INSTALL"
else
  echo "==> Creating release $TAG"
  gh release create "$TAG" "$DMG" -R "$REPO" \
    --title "$NAME $VERSION" \
    --notes "${NOTES_TEXT:+$NOTES_TEXT

}$INSTALL"
fi
publish_appcast
echo "==> https://github.com/$REPO/releases/tag/$TAG"
