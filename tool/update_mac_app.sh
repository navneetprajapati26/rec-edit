#!/bin/zsh
# Builds the Mac app and puts it in place of the installed one, after a checked backup.
# Nothing is deleted: the old app and a copy of the data stay in the backup folder.
#
#   zsh tool/update_mac_app.sh                # build, back up, install, open
#   zsh tool/update_mac_app.sh --no-build     # install the last release build
#   RECEDIT_APP=/Applications/RECedit.app zsh tool/update_mac_app.sh
set -euo pipefail
cd "${0:A:h}/.."

app=${RECEDIT_APP:-$HOME/Downloads/RECedit.app}
backups=${RECEDIT_BACKUPS:-$HOME/RECedit-backups}
products=build/macos/Build/Products/Release
built=$products/RECedit.app
container=$HOME/Library/Containers/com.recedit.xyz/Data/Library
data="$container/Application Support/RECedit"
settings=$container/Preferences/com.recedit.xyz.plist

fail() { print -u2 "Stopped: $1"; exit 1 }
running() { pgrep -f '/RECedit\.app/Contents/MacOS/RECedit' >/dev/null }
signed() { codesign --verify --deep --strict "$1" 2>/dev/null }
sums() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 shasum) }

[[ $# -eq 0 || ( $# -eq 1 && $1 == --no-build ) ]] || fail "unknown option. Use --no-build or nothing."
running && fail "RECedit is open. Save your work, quit it and try again."
[[ -d $app ]] || fail "there is no app at $app. Set RECEDIT_APP to the right place."
[[ -d $data ]] || fail "the app's data was not found at $data."
[[ -e $app.new ]] && fail "$app.new is left from an earlier try. Look at it and move it away."

if [[ ${1:-} != --no-build ]]; then
  fvm flutter build macos --release
  if ! signed $built; then
    # Xcode sometimes keeps an old part. Set the products aside and build them again.
    mv $products $products-old-$(date +%Y%m%d-%H%M%S)
    fvm flutter build macos --release
  fi
fi
[[ -d $built ]] || fail "there is no release build. Run again without --no-build."
signed $built || fail "the signature of the new build is not valid."
running && fail "RECedit was opened during the build. Quit it and use --no-build."

backup=$backups/$(date +%Y-%m-%d-%H%M%S)
mkdir -p $backups
mkdir $backup
cp -cR "$data" $backup/RECedit-data
[[ -f $settings ]] && cp $settings $backup/
sums "$data" >$backup/checksums.txt
(cd $backup/RECedit-data && shasum -c --quiet ../checksums.txt) || fail "the backup does not match the data."
print "Backup checked: $(wc -l <$backup/checksums.txt | tr -d ' ') files in $backup"

ditto $built $app.new
signed $app.new || fail "the copied app is not valid. The installed app was not changed."
mv $app $backup/RECedit.app
mv $app.new $app
print "Installed: $app"
open $app
