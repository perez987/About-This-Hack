#!/bin/zsh
# Publishes the DMG that release.sh built. The same script is used in both repositories; it
# tells the translucent-window variant by its app target, "About This Hack-glass".
#
# About-This-Hack (normal variant):
#   1. a GitHub Release (tag and title <version>, e.g. 5.1.5, no "v" as in earlier releases) in
#      perez987/About-This-Hack holding About.This.Hack.<version>.dmg, tagged on the commit the
#      DMG was built from
#   2. the Sparkle update feed appcast-6.xml (repository root, on main) pointing at that DMG.
#      This is the feed SUFeedURL in Info.plist reads.
#   3. a "## <version> - <date>" entry at the top of Releases-changelog.md
# About-This-Hack-glass (publish the normal variant of the same version first):
#   1. About.This.Hack-glass.<version>.dmg added to that same GitHub Release
#   2. the feed appcast-6glass.xml, which lives in the About-This-Hack checkout next to this
#      repository (../About-This-Hack, on main), pointing at that DMG
# Then it checks that the DMG URL in the feed can be downloaded.
#
# Usage (from anywhere), one change per line, in English and in Spanish:
#   RELEASE_NOTES=$'First change\nSecond change' \
#   RELEASE_NOTES_ES=$'Primer cambio\nSegundo cambio' ./Scripts/publish.sh
#   RELEASE_TITLE='Short summary' RELEASE_NOTES=$'…' RELEASE_NOTES_ES=$'…' ./Scripts/publish.sh
# The notes are listed on the GitHub Release, added at the top of the feed's English description
# as "What's New in <app> <version>" (any earlier history in the description is kept) and in
# Releases-changelog.md. RELEASE_NOTES_ES goes only to the feed, at the top of its
# <description xml:lang="es"> as "Novedades de <app> <version>": Sparkle shows that one to
# users whose app runs in Spanish, and the English one to the rest. HTML such as
# <i>…</i> is allowed. RELEASE_TITLE (optional) is the bold line of the changelog entry. The
# glass variant uses the notes only for its feed.
#
# If an earlier run stopped half way (the DMG is on the release but the feed wasn't updated),
# running it again finishes the job instead of uploading the DMG a second time.
#
# Needs: release.sh run first on committed code; main in step with origin/main (in both
# checkouts for the glass variant); `gh` installed and signed in (gh auth login); the Sparkle
# EdDSA private key in the login keychain (the one matching SUPublicEDKey in Info.plist).
# Sparkle's generate_keys stores it under the account "ed25519" unless --account was used; if
# you used another account, run with SPARKLE_ACCOUNT=<name>.

# This script uses zsh syntax: if started with sh/bash, run it again under zsh.
[ -n "${ZSH_VERSION:-}" ] || exec /bin/zsh "$0" "$@"

set -euo pipefail

SCRIPT_DIR="${0:A:h}"                 # .../<repository>/Scripts
REPO_ROOT="${SCRIPT_DIR:h}"           # .../<repository> (git repository root)
XCODE_DIR="$REPO_ROOT/Xcode-project"  # where "About This Hack.xcodeproj" lives
PROJECT="$XCODE_DIR/About This Hack.xcodeproj"   # same project name in both repositories
REPO=perez987/About-This-Hack         # GitHub repository that holds the releases and feeds
BRANCH=main                           # SUFeedURL reads the feeds from this branch
CHANGELOG=Releases-changelog.md
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-ed25519}"
WORK="$HOME/Library/Caches/AboutThisHackRelease"
if grep -q 'name = "About This Hack-glass";' "$PROJECT/project.pbxproj"; then
  VARIANT=glass
  APP="About This Hack-glass"         # app target and PRODUCT_NAME
  SCHEME="About This Hack-glass"      # shared scheme (xcshareddata/xcschemes)
  ASSET_BASE="About.This.Hack-glass"
  FEED=appcast-6glass.xml
  FEED_ROOT="${REPO_ROOT:h}/About-This-Hack"   # checkout of the About-This-Hack repository
  WORK+="-glass"
else
  VARIANT=normal
  APP="About This Hack"
  SCHEME="About This Hack"            # shared scheme (xcshareddata/xcschemes)
  ASSET_BASE="About.This.Hack"
  FEED=appcast-6.xml
  FEED_ROOT="$REPO_ROOT"
fi
APPCAST="$FEED_ROOT/$FEED"
git=(git -C "$REPO_ROOT")             # the repository the DMG was built from
fgit=(git -C "$FEED_ROOT")            # the repository that holds the feed (the same one if normal)

# --- Checks ---------------------------------------------------------------------------------
command -v gh >/dev/null || { echo "gh is missing: brew install gh && gh auth login"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh isn't signed in: gh auth login"; exit 1; }

SIGN_UPDATE="$WORK/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -x "$SIGN_UPDATE" ]] || { echo "Sparkle's sign_update isn't there — run release.sh first."; exit 1; }

[[ -f "$APPCAST" ]] || { echo "No $APPCAST"; exit 1; }
[[ "$VARIANT" == glass || -f "$REPO_ROOT/$CHANGELOG" ]] || { echo "No $REPO_ROOT/$CHANGELOG"; exit 1; }

# The push at the end must carry only the feed (and changelog) commit, and the release must
# come from code that is on GitHub: no uncommitted changes, and main the same as origin/main.
in_step() {  # <repository root>
  local r=(git -C "$1") b
  b=$($r rev-parse --abbrev-ref HEAD)
  [[ "$b" == "$BRANCH" ]] || { echo "Switch $1 to $BRANCH first (now on $b)."; exit 1; }
  $r diff --quiet HEAD -- || { $r status --short --untracked-files=no
    echo "Uncommitted changes in $1: commit or discard them first."; exit 1; }
  $r fetch -q origin "$BRANCH"
  [[ "$($r rev-parse HEAD)" == "$($r rev-parse "origin/$BRANCH")" ]] || {
    $r status -sb | head -1
    echo "$BRANCH in $1 isn't the same as origin/$BRANCH: push (or pull) first."; exit 1; }
}
in_step "$REPO_ROOT"
[[ "$FEED_ROOT" == "$REPO_ROOT" ]] || in_step "$FEED_ROOT"
HEAD_COMMIT=$($git rev-parse HEAD)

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

settings=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>&1) \
  || { print -r -- "$settings"; echo "xcodebuild -showBuildSettings failed"; exit 1; }
VERSION=$(setting MARKETING_VERSION)
BUILD=$(setting CURRENT_PROJECT_VERSION)
MINIMUM=$(setting MACOSX_DEPLOYMENT_TARGET)
[[ -n "$VERSION" && -n "$BUILD" && -n "$MINIMUM" ]] || { print -r -- "$settings" | grep -E "^Build settings for action|MARKETING_VERSION|CURRENT_PROJECT_VERSION" | head -10
     echo "Couldn't read the version from $PROJECT"; exit 1; }
TAG="$VERSION"
ASSET="$ASSET_BASE.$VERSION.dmg"
DMG="$REPO_ROOT/Distribute/$ASSET"
URL="https://github.com/$REPO/releases/download/$TAG/$ASSET"

[[ -f "$DMG" ]] || { echo "No $DMG — run release.sh first."; exit 1; }

# The commit release.sh built the DMG from; a new release is tagged on it.
SOURCE_COMMIT=$(cat "$DMG.commit" 2>/dev/null || true)
case "$SOURCE_COMMIT" in
  "") echo "No $DMG.commit: rebuild the DMG with release.sh."; exit 1 ;;
  dirty) echo "$ASSET was built with uncommitted changes (ALLOW_DIRTY=1): rebuild it from committed code."; exit 1 ;;
esac
$git merge-base --is-ancestor "$SOURCE_COMMIT" "origin/$BRANCH" 2>/dev/null \
  || { echo "$ASSET was built from ${SOURCE_COMMIT:0:7}, which isn't on origin/$BRANCH."; exit 1; }
[[ "$SOURCE_COMMIT" == "$HEAD_COMMIT" ]] \
  || echo "    Note: $ASSET was built from ${SOURCE_COMMIT:0:7}; $BRANCH has moved on to ${HEAD_COMMIT:0:7}."

# Checks that a URL downloads (following GitHub's redirect), trying a few times.
url_ok() {
  local code
  for attempt in 1 2 3 4 5; do
    code=$(curl -sIL -o /dev/null -w '%{http_code}' "$1" || true)
    [[ "$code" == 200 ]] && return 0
    sleep 3
  done
  echo "    $1 answered HTTP $code"
  return 1
}

# --- What is already published (an earlier run may have stopped half way) ------------------
release_exists=0
gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1 && release_exists=1
asset_uploaded=0
if (( release_exists )); then
  # Read the list first: with pipefail, "gh … | grep -q" can fail when grep stops early.
  uploaded=$(gh release view "$TAG" --repo "$REPO" --json assets -q '.assets[].name')
  grep -qxF "$ASSET" <<< "$uploaded" && asset_uploaded=1
elif [[ "$VARIANT" == glass ]]; then
  echo "Release $TAG doesn't exist yet: publish About This Hack $VERSION (About-This-Hack) first."
  exit 1
fi
feed_version=$(sed -n 's:.*<sparkle\:shortVersionString>\(.*\)</sparkle\:shortVersionString>.*:\1:p' "$APPCAST" | head -1)
feed_url=$(sed -n 's:.*url="\([^"]*\)".*:\1:p' "$APPCAST" | head -1)

if (( asset_uploaded )) && [[ "$feed_version" == "$VERSION" && "$feed_url" == "$URL" ]]; then
  echo "$APP $VERSION is already published (release $TAG and $FEED)."
  url_ok "$URL" && echo "    $URL downloads." || exit 1
  echo "    For a new release raise MARKETING_VERSION and CURRENT_PROJECT_VERSION first."
  exit 0
fi

if (( asset_uploaded )); then
  echo "==> $ASSET is already on release $TAG but $FEED doesn't point at it yet: finishing the job."
  # The feed's signature is made from the local DMG, so the uploaded one must be the same file.
  remote_size=$(gh release view "$TAG" --repo "$REPO" --json assets \
    -q ".assets[] | select(.name == \"$ASSET\") | .size")
  local_size=$(stat -f %z "$DMG")
  if [[ -n "$remote_size" && "$remote_size" != "$local_size" ]]; then
    echo "The $ASSET on release $TAG ($remote_size bytes) isn't the one in Distribute/ ($local_size bytes)."
    echo "Replace it with: gh release upload $TAG \"$DMG\" --clobber --repo $REPO, then run again."
    exit 1
  fi
fi

# --- Release notes --------------------------------------------------------------------------
[[ "${RELEASE_NOTES:-}${RELEASE_NOTES_ES:-}" != *']]>'* ]] || { echo "The release notes can't contain ]]>."; exit 1; }
changes=("${(@f)${RELEASE_NOTES:-}}")
changes=(${changes:#})                       # drop empty lines
# Every version in the feed gets its own "What's New" list, so notes are required.
(( ${#changes} )) || { echo "Set RELEASE_NOTES, e.g. RELEASE_NOTES=\$'First change\\nSecond change' $0"; exit 1; }
changes_es=("${(@f)${RELEASE_NOTES_ES:-}}")
changes_es=(${changes_es:#})
# Required too: without them Spanish-speaking users would not see what is new in this version.
(( ${#changes_es} )) || { echo "Set RELEASE_NOTES_ES too (the same notes in Spanish), e.g. RELEASE_NOTES_ES=\$'Primer cambio\\nSegundo cambio'"; exit 1; }
notes=$(printf -- '- %s\n' "${changes[@]}")

echo "==> $APP $VERSION ($BUILD) → $REPO $TAG, built from ${SOURCE_COMMIT:0:7}"

# --- Sparkle signature ----------------------------------------------------------------------
echo "==> Signing the update for Sparkle (keychain account: $SPARKLE_ACCOUNT)"
# Prints: sparkle:edSignature="…" length="…"
signature=$("$SIGN_UPDATE" --account "$SPARKLE_ACCOUNT" "$DMG")
[[ "$signature" == *edSignature=* && "$signature" == *length=* ]] || { echo "sign_update failed: $signature"; exit 1; }

# --- GitHub Release -------------------------------------------------------------------------
if (( asset_uploaded )); then
  :                                          # nothing to upload
elif (( release_exists )); then
  echo "==> Adding $ASSET to release $TAG"
  gh release upload "$TAG" "$DMG" --repo "$REPO"
else
  echo "==> Creating GitHub Release $TAG with $ASSET"
  gh release create "$TAG" "$DMG" --repo "$REPO" --target "$SOURCE_COMMIT" \
    --title "$VERSION" --notes "$notes"
fi

# --- Update feed and changelog --------------------------------------------------------------
# The glass DMG has no changelog entry of its own.
files=("$FEED") changelog_path=""
if [[ "$VARIANT" == normal ]]; then files+=("$CHANGELOG"); changelog_path="$REPO_ROOT/$CHANGELOG"; fi
echo "==> Updating ${(j: and :)files}"
APPCAST="$APPCAST" CHANGELOG="$changelog_path" APPNAME="$APP" VERSION="$VERSION" \
BUILD="$BUILD" MINIMUM="$MINIMUM" SIGNATURE="$signature" \
PUBDATE="$(LC_ALL=C date "+%a, %d %b %Y %H:%M:%S %z")" \
LOGDATE="$(LC_ALL=C date "+%b %-d, %Y")" \
URL="$URL" CHANGES="${(pj:\n:)changes}" CHANGES_ES="${(pj:\n:)changes_es}" TITLE="${RELEASE_TITLE:-}" \
/usr/bin/python3 - <<'PY'
import os, re, sys

e = os.environ
path = e["APPCAST"]
feed = os.path.basename(path)
with open(path, encoding="utf-8") as f:
    xml = f.read()

start = xml.find("<item>")
end = xml.find("</item>", start)
if start < 0 or end < 0:
    sys.exit(f"{feed}: no <item> found")
item = xml[start:end]

def replace(pattern, new):
    global item
    item, n = re.subn(pattern, lambda m: new, item, count=1, flags=re.S)
    if n != 1:
        sys.exit(f"{feed}: {pattern!r} not found in <item>")

name, v = e["APPNAME"], e["VERSION"]
sig = re.search(r'sparkle:edSignature="([^"]+)"', e["SIGNATURE"])
length = re.search(r'length="(\d+)"', e["SIGNATURE"])
if not sig or not length:
    sys.exit("sign_update output not understood: " + e["SIGNATURE"])

replace(r"<title>.*?</title>", f"<title>Version {v}</title>")
replace(r"<pubDate>.*?</pubDate>", f"<pubDate>{e['PUBDATE']}</pubDate>")
replace(r"<sparkle:version>.*?</sparkle:version>", f"<sparkle:version>{e['BUILD']}</sparkle:version>")
replace(r"<sparkle:shortVersionString>.*?</sparkle:shortVersionString>",
        f"<sparkle:shortVersionString>{v}</sparkle:shortVersionString>")
replace(r"<sparkle:minimumSystemVersion>.*?</sparkle:minimumSystemVersion>",
        f"<sparkle:minimumSystemVersion>{e['MINIMUM']}</sparkle:minimumSystemVersion>")
replace(r"<enclosure\b.*?/>",
        "<enclosure\n"
        f"                url=\"{e['URL']}\"\n"
        f"                length=\"{length.group(1)}\"\n"
        f"                sparkle:edSignature=\"{sig.group(1)}\"\n"
        "                type=\"application/octet-stream\"\n"
        "            />")

def lines(key):
    return [c.strip() for c in e.get(key, "").split("\n") if c.strip()]

def add_notes(lang, title, notes):
    """Adds this version's list on top of the history in <description xml:lang="lang">."""
    global item
    if f"<h3>{title}</h3>" in item:
        # An earlier run already listed this version's changes: don't list them twice.
        print(f"    {feed} already has \"{title}\"; its list is kept as it is.")
        return
    block = (f"\n\t\t\t\t<h3>{title}</h3>\n\t\t\t\t<ul>\n"
             + "".join(f"\t\t\t\t\t<li>{c}</li>\n" for c in notes)
             + "\t\t\t\t</ul>")
    item, n = re.subn(rf'(<description xml:lang="{lang}"><!\[CDATA\[)',
                      lambda m: m.group(1) + block, item, count=1)
    if n != 1:
        sys.exit(f'{feed}: no <description xml:lang="{lang}"><![CDATA[ found in <item>')

changes = lines("CHANGES")
add_notes("en", f"What's New in {name} {v}", changes)
add_notes("es", f"Novedades de {name} {v}", lines("CHANGES_ES"))

with open(path, "w", encoding="utf-8") as f:
    f.write(xml[:start] + item + xml[end:])

# Releases-changelog.md: newest entry first, right under the "# …" heading.
log_path = e.get("CHANGELOG", "")
if not log_path:
    sys.exit(0)
with open(log_path, encoding="utf-8") as f:
    log = f.read()
if re.search(rf"^## {re.escape(v)}\b", log, flags=re.M):
    print(f"    {os.path.basename(log_path)} already has an entry for {v}; left as it is.")
else:
    entry = f"## {v} - {e['LOGDATE']}\n\n"
    if e.get("TITLE", "").strip():
        entry += f"**{e['TITLE'].strip()}**\n\n"
    entry += "".join(f"- {c}\n" for c in changes) + "\n"
    m = re.search(r"^## ", log, flags=re.M)
    if m:
        log = log[:m.start()] + entry + log[m.start():]
    else:
        log = log.rstrip("\n") + "\n\n" + entry
    with open(log_path, "w", encoding="utf-8") as f:
        f.write(log)
PY

$fgit add "${files[@]}"
if $fgit diff --cached --quiet; then
  echo "    ${(j: and :)files} already up to date."
else
  $fgit commit -q -m "Publish update feed for $APP $VERSION"
  $fgit push -q origin "$BRANCH"
fi

# --- Check the download -------------------------------------------------------------------
echo "==> Checking that the DMG in the feed downloads"
url_ok "$URL" || { echo "The feed points at a DMG that can't be downloaded: check release $TAG."; exit 1; }
echo "==> Done: https://github.com/$REPO/releases/tag/$TAG"
echo "    (raw.githubusercontent.com may serve the old $FEED for a few minutes)"
[[ "$VARIANT" == glass ]] \
  || echo "    For the glass DMG run release.sh and publish.sh in About-This-Hack-glass."
