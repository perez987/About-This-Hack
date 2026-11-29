#!/bin/zsh
# Builds a signed, notarized DMG of About This Hack that opens without Gatekeeper warnings
# on any Mac:
#   <repo>/Distribute/About.This.Hack.<version>.dmg              (About-This-Hack)
#   <repo>/Distribute/About.This.Hack-glass.<version>.dmg        (About-This-Hack-glass)
# Then publish.sh uploads it to the GitHub Release and updates its Sparkle feed
# (appcast-6.xml, or appcast-6glass.xml for the glass variant).
#
# The same script is used in both repositories: it tells the translucent-window variant by
# its app target, "About This Hack-glass", in the Xcode project.
#
# Usage:
#   ./release.sh                    full run: archive, export, notarize app, DMG
#   DMG_ONLY=1 ./release.sh         reuse the app already notarized in the cache
#                                   and only rebuild, sign and notarize the DMG
#   DMG_TOOL=node ./release.sh      choose how the DMG is made (see below)
#   ALLOW_DIRTY=1 ./release.sh      build even with uncommitted changes (test DMG only:
#                                   publish.sh refuses to publish it)
#
# Before building, it stops if the DMG is already on release <version> on GitHub (for the
# normal variant: if the release exists at all), if the feed announces a higher build, or if
# there are uncommitted changes. Next to the DMG it writes <dmg>.commit with the commit it was
# built from; publish.sh checks it and tags the release on it.
#
# DMG_TOOL:
#   appdmg (default)  appdmg (npm) with our own background (Xcode-project/Backgrounds/background.png and
#                     background@2x.png) and icon layout. Writes the window layout (.DS_Store)
#                     directly, without scripting Finder, so it works on Tahoe on Intel.
#   node              sindresorhus' create-dmg (npm) with its own standard design.
#
# Needs, all kept OUT of this repository:
#   - a "Developer ID Application" certificate (team ER43ZD2S4U) in the login keychain
#   - notarization credentials stored once in the keychain (the app-specific password is typed
#     at the prompt, never written in a file):
#       xcrun notarytool store-credentials "notary-profile" --apple-id <your Apple ID> --team-id ER43ZD2S4U
#   - the DMG tool: npm install -g appdmg   (or npm install -g create-dmg for DMG_TOOL=node)
#
# Before each release raise MARKETING_VERSION (e.g. 5.1.5) and CURRENT_PROJECT_VERSION
# (e.g. 1665) in the project: Sparkle compares the build number.

# This script uses zsh syntax. If it was started with "sh release.sh" or "bash release.sh",
# run it again under zsh.
[ -n "${ZSH_VERSION:-}" ] || exec /bin/zsh "$0" "$@"

set -euo pipefail

SCRIPT_DIR="${0:A:h}"                 # .../About-This-Hack/Scripts
REPO_ROOT="${SCRIPT_DIR:h}"           # .../About-This-Hack (git repository root)
XCODE_DIR="$REPO_ROOT/Xcode-project"  # where "About This Hack.xcodeproj" lives
SCHEME="About This Hack"              # project and scheme name
PROJECT="$XCODE_DIR/$SCHEME.xcodeproj"
REPO=perez987/About-This-Hack         # GitHub repository that holds the releases
if grep -q 'name = "About This Hack-glass";' "$PROJECT/project.pbxproj"; then
  VARIANT=glass
  APP="About This Hack-glass"         # app target and PRODUCT_NAME: the .app and the DMG volume
  ASSET_BASE="About.This.Hack-glass"  # DMG file name (no spaces)
  ARCHIVE_NAME="AboutThisHack-glass"  # archive/zip names in the cache (no spaces)
  FEED=appcast-6glass.xml             # its SUFeedURL, in the About-This-Hack repository
  FEED_ROOT="${REPO_ROOT:h}/About-This-Hack"   # checkout of the About-This-Hack repository
else
  VARIANT=normal
  APP="About This Hack"
  ASSET_BASE="About.This.Hack"
  ARCHIVE_NAME="AboutThisHack"
  FEED=appcast-6.xml
  FEED_ROOT="$REPO_ROOT"
fi
TEAM=ER43ZD2S4U
IDENTITY="Developer ID Application"
NOTARY_PROFILE=notary-profile
# Built outside the repository and outside synced folders (iCloud/Dropbox add extended
# attributes that make code signing fail).
WORK="$HOME/Library/Caches/AboutThisHackRelease"
[[ "$VARIANT" == glass ]] && WORK+="-glass"   # its own cache, so the two builds don't mix
DIST="$REPO_ROOT/Distribute"
APP_PATH="$WORK/export/$APP.app"
DMG_TOOL="${DMG_TOOL:-appdmg}"
DMG_ONLY="${DMG_ONLY:-0}"
ALLOW_DIRTY="${ALLOW_DIRTY:-0}"
APP_COMMIT="$WORK/app.commit"         # commit the cached app was built from (for DMG_ONLY)
BG="$XCODE_DIR/Backgrounds/background.png"         # 600 × 380
BG2="$XCODE_DIR/Backgrounds/background@2x.png"     # 1200 × 760

# --- Checks ---------------------------------------------------------------------------------
identities=$(security find-identity -v -p codesigning)
grep -qF "$IDENTITY" <<< "$identities" \
  || { echo "No \"$IDENTITY\" certificate in the keychain."; exit 1; }

# Finds the DMG tool before the long build, so a missing tool fails at once.
case "$DMG_TOOL" in
  appdmg)
    # A global appdmg, or the copy that the npm create-dmg already brings with it.
    APPDMG=()
    if command -v appdmg >/dev/null; then
      APPDMG=("$(command -v appdmg)")
    elif command -v npm >/dev/null; then
      npm_root="$(npm root -g 2>/dev/null)"
      for js in "$npm_root/appdmg/bin/appdmg.js" "$npm_root/create-dmg/node_modules/appdmg/bin/appdmg.js"; do
        if [[ -f "$js" ]]; then APPDMG=(node "$js"); break; fi
      done
    fi
    (( ${#APPDMG} )) || { echo "appdmg is missing: npm install -g appdmg"; exit 1; }
    [[ -f "$BG" && -f "$BG2" ]] || { echo "Missing $BG or $BG2"; exit 1; }
    ;;
  node)
    command -v create-dmg >/dev/null \
      || { echo "The npm create-dmg is missing: npm install -g create-dmg"; exit 1; }
    ;;
  *) echo "Unknown DMG_TOOL=$DMG_TOOL (use appdmg or node)"; exit 1 ;;
esac

# Submits a file to Apple's notary service and fails if it isn't accepted.
notarize() {
  local file=$1 out id
  out=$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json) || true
  print -r -- "$out"
  if ! print -r -- "$out" | grep -q '"status" *: *"Accepted"'; then
    id=$(print -r -- "$out" | sed -n 's/.*"id" *: *"\([^"]*\)".*/\1/p' | head -1)
    echo "Notarization failed for $file"
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE"
    exit 1
  fi
}

# Reads a build setting of the app target only (the scheme also lists the test target).
# xcodebuild quotes target names with spaces: Build settings for action build and target "About This Hack":
setting() {
  print -r -- "$settings" | awk -F' = ' -v key="$1" -v target="$APP" '
    { sub(/\r$/, "") }
    /^Build settings for action / {
      name = $0; sub(/.* and target /, "", name); sub(/:[ \t]*$/, "", name); gsub(/"/, "", name)
      inapp = (name == target); next
    }
    inapp { k = $1; gsub(/^[ \t]+|[ \t]+$/, "", k); if (k == key) { print $2; exit } }'
}

# --- Version --------------------------------------------------------------------------------
settings=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>&1) \
  || { print -r -- "$settings"; echo "xcodebuild -showBuildSettings failed"; exit 1; }
VERSION=$(setting MARKETING_VERSION)
BUILD=$(setting CURRENT_PROJECT_VERSION)
[[ -n "$VERSION" && -n "$BUILD" ]] || { print -r -- "$settings" | grep -E "^Build settings for action|MARKETING_VERSION|CURRENT_PROJECT_VERSION" | head -10
     echo "Couldn't read the version from $PROJECT"; exit 1; }
echo "==> $APP $VERSION ($BUILD), DMG made with $DMG_TOOL"

# --- Is this version still unpublished? (checked now, before the long build) ----------------
DMG_NAME="$ASSET_BASE.$VERSION.dmg"
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  if [[ "$VARIANT" == glass ]]; then
    # The glass DMG is added to the release that the normal variant created.
    # Read the list first: with pipefail, "gh … | grep -q" can fail when grep stops early.
    uploaded=$(gh release view "$VERSION" --repo "$REPO" --json assets -q '.assets[].name' 2>/dev/null || true)
    if grep -qxF "$DMG_NAME" <<< "$uploaded"; then
      echo "$DMG_NAME is already on release $VERSION. Raise MARKETING_VERSION and CURRENT_PROJECT_VERSION first."
      exit 1
    fi
  elif gh release view "$VERSION" --repo "$REPO" >/dev/null 2>&1; then
    echo "Release $VERSION already exists on GitHub. Raise MARKETING_VERSION and CURRENT_PROJECT_VERSION first."
    exit 1
  fi
else
  echo "    (gh missing or not signed in: can't check whether release $VERSION already exists)"
fi
# Sparkle only offers a build number higher than the one installed, so the feed's must not be higher.
feed_build=$(sed -n 's:.*<sparkle\:version>\([0-9]*\)</sparkle\:version>.*:\1:p' "$FEED_ROOT/$FEED" 2>/dev/null | head -1)
if [[ -n "$feed_build" ]] && (( feed_build > BUILD )); then
  echo "$FEED already announces build $feed_build, higher than this build $BUILD. Raise CURRENT_PROJECT_VERSION."
  exit 1
fi

# --- Which commit is being built ------------------------------------------------------------
# publish.sh tags the release on this commit, so the DMG must come from committed code.
# ALLOW_DIRTY=1 builds anyway (for a test DMG); publish.sh then refuses to publish it.
if git -C "$REPO_ROOT" diff --quiet HEAD --; then
  SOURCE_COMMIT=$(git -C "$REPO_ROOT" rev-parse HEAD)
elif [[ "$ALLOW_DIRTY" == 1 ]]; then
  echo "    Uncommitted changes are built in (ALLOW_DIRTY=1): this DMG can't be published."
  SOURCE_COMMIT=dirty
else
  git -C "$REPO_ROOT" status --short --untracked-files=no
  echo "Uncommitted changes: commit them first (or ALLOW_DIRTY=1 for a test DMG that won't be published)."
  exit 1
fi
mkdir -p "$WORK" "$DIST"

if [[ "$DMG_ONLY" == 1 ]]; then
  # --- Reuse the app from the last full run ---------------------------------------------------
  [[ -d "$APP_PATH" ]] || { echo "No $APP_PATH: run once without DMG_ONLY=1."; exit 1; }
  built=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_PATH/Contents/Info.plist")
  [[ "$built" == "$BUILD" ]] \
    || { echo "The cached app is build $built, the project is $BUILD: run without DMG_ONLY=1."; exit 1; }
  xcrun stapler validate "$APP_PATH" >/dev/null \
    || { echo "The cached app isn't notarized: run without DMG_ONLY=1."; exit 1; }
  cached_commit=$(cat "$APP_COMMIT" 2>/dev/null || echo unknown)
  if [[ "$cached_commit" != "$SOURCE_COMMIT" ]]; then
    echo "    The cached app was built from $cached_commit, not from $SOURCE_COMMIT."
    [[ "$ALLOW_DIRTY" == 1 ]] || { echo "Run without DMG_ONLY=1 to rebuild it."; exit 1; }
    SOURCE_COMMIT=dirty
  fi
  echo "==> Reusing the notarized app in $APP_PATH"
else
  rm -rf "$WORK/export" "$WORK/$ARCHIVE_NAME.xcarchive" "$WORK/$ARCHIVE_NAME.zip" "$APP_COMMIT"

  # --- Archive and export -------------------------------------------------------------------
  echo "==> Archiving a Release build"
  # DerivedData is kept between runs: publish.sh uses Sparkle's sign_update from it.
  xcodebuild archive -quiet \
    -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination "generic/platform=macOS" \
    -archivePath "$WORK/$ARCHIVE_NAME.xcarchive" -derivedDataPath "$WORK/DerivedData" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM"

  echo "==> Exporting, signed with Developer ID"
  cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>$IDENTITY</string>
</dict>
</plist>
PLIST
  xcodebuild -exportArchive -quiet \
    -archivePath "$WORK/$ARCHIVE_NAME.xcarchive" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" \
    -exportPath "$WORK/export"
  [[ -d "$APP_PATH" ]] || { echo "The export didn't produce $APP_PATH"; exit 1; }
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"

  # --- Notarize the app ---------------------------------------------------------------------
  echo "==> Notarizing the app"
  ditto -c -k --keepParent "$APP_PATH" "$WORK/$ARCHIVE_NAME.zip"
  notarize "$WORK/$ARCHIVE_NAME.zip"
  xcrun stapler staple "$APP_PATH"
  print -r -- "$SOURCE_COMMIT" > "$APP_COMMIT"
fi

# --- DMG ------------------------------------------------------------------------------------
echo "==> Building the DMG"
DMG="$DIST/$DMG_NAME"
rm -f "$DMG" "$DMG.commit"

case "$DMG_TOOL" in
  appdmg)
    # Window 600 × 380, the size of the background. 148-point icons at 160 and 440 across
    # (even about the 300-point middle) and 205 down, level with the arrow in the background.
    # appdmg picks up background@2x.png next to background.png for Retina displays.
    cat > "$WORK/appdmg.json" <<JSON
{
  "title": "$APP",
  "background": "$BG",
  "icon-size": 148,
  "window": { "size": { "width": 600, "height": 380 } },
  "format": "UDZO",
  "contents": [
    { "x": 160, "y": 205, "type": "file", "path": "$APP_PATH" },
    { "x": 440, "y": 205, "type": "link", "path": "/Applications" }
  ]
}
JSON
    "${APPDMG[@]}" "$WORK/appdmg.json" "$DMG"
    ;;
  node)
    # Its own design (app icon on a disk image, standard background). We sign the DMG below.
    rm -rf "$WORK/node-dmg"
    mkdir -p "$WORK/node-dmg"
    create-dmg "$APP_PATH" "$WORK/node-dmg" --overwrite --no-code-sign --dmg-title="$APP"
    made=("$WORK"/node-dmg/*.dmg(N))
    (( ${#made} == 1 )) || { echo "create-dmg didn't leave one DMG in $WORK/node-dmg"; exit 1; }
    mv "$made[1]" "$DMG"
    ;;
esac
[[ -f "$DMG" ]] || { echo "No DMG was made at $DMG"; exit 1; }

echo "==> Signing and notarizing the DMG"
codesign --force --sign "$IDENTITY" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "==> What Gatekeeper will say on another Mac"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
spctl --assess --type execute --verbose=2 "$APP_PATH"
print -r -- "$SOURCE_COMMIT" > "$DMG.commit"
echo "==> Done: $DMG (built from ${SOURCE_COMMIT:0:7})"
echo "    Next: RELEASE_NOTES=\$'First line of the release notes\\nSecond line of the release notes' ./Scripts/publish.sh"
