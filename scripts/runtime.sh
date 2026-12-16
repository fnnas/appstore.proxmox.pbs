#!/usr/bin/env bash
set -euo pipefail
source /work/versions.env
src=$1
out=$2
assets=/work/.build/assets
root=$(mktemp -d /tmp/appstore-pbs-debs.XXXXXXXX)
mkdir -p "$assets" "$root"
mkdir -p "$out/../rust" "$out/app/bin" "$out/app/lib" "$out/app/share"
for program in api proxy manager; do
    install -m755 "/work/.build/bin/proxmox-backup-$program" "$out/app/bin/"
    binary="$out/app/bin/proxmox-backup-$program"
    symbols="$out/../rust/proxmox-backup-$program.debug"
    objcopy --only-keep-debug "$binary" "$symbols"
    strip --strip-unneeded "$binary"
    objcopy --add-gnu-debuglink="$symbols" "$binary"
done
while read -r path; do
    [[ -e $path ]] || { printf 'Missing runtime library %s\n' "$path" >&2; exit 1; }
    cp -L --preserve=mode "$path" "$out/app/lib/${path##*/}"
done < <(
    for program in "$out"/app/bin/*; do
        ldd "$program" | awk '/not found/ {print $1} /=> \// {print $3} /^\s*\// {print $1}'
    done | sort -u
)
install -m755 /lib64/ld-linux-x86-64.so.2 "$out/app/lib/ld-linux-x86-64.so.2"

cd "$assets"
while read -r deb; do
    dpkg-deb -x "$deb" "$root"
done < packages.list

share=$out/app/share
for dir in javascript fonts-font-awesome pbs-i18n proxmox-backup; do
    cp -a "$root/usr/share/$dir" "$share/"
done
mkdir -p "$share/doc/proxmox-backup" "$share/licenses"
cp -a "$root/usr/share/doc/proxmox-backup/html" "$share/doc/proxmox-backup/"
find "$root/usr/share/doc" -name copyright -print0 | while IFS= read -r -d '' file; do
    cp -L "$file" "$share/licenses/$(basename "$(dirname "$file")").copyright"
done
cp "$src/debian/copyright" "$share/licenses/PBS-copyright"
ui=$share/javascript/proxmox-backup
cd "$src/www"
js=$(printf 'list-js:\n\t@echo $(JSSRC)\n' | make -s -f Makefile -f - list-js)
cat OnlineHelpInfo.js $js > "$ui/js/proxmox-backup-gui.js"
cp index.hbs "$ui/index.hbs"
cp package/package.js "$ui/js/package.js"
# Use the installed official asset trees after resolving links to sibling Debian trees.
mkdir -p "$share/fonts-font-awesome/fonts"
for file in "$root"/usr/share/fonts-font-awesome/fonts/*; do
    [[ -L $file ]] || continue
    dest=$(readlink "$file")
    if [[ $dest == /* && -f $root$dest ]]; then
        cp --remove-destination "$root$dest" "$share/fonts-font-awesome/fonts/${file##*/}"
    elif [[ -f $file ]]; then
        cp --remove-destination -L "$file" "$share/fonts-font-awesome/fonts/${file##*/}"
    fi
done

# The application installer sets permissions recursively. Ship regular files for
# asset links and omit links whose optional Debian targets are not packaged.
html=$share/doc/proxmox-backup/html
cp --remove-destination "$root/usr/share/doc/proxmox-backup/proxmox-backup.pdf" "$html/"
# These Debian links would otherwise expand into three additional Ext JS trees.
for tool in api-viewer lto-barcode prune-simulator; do
    test -L "$html/$tool/extjs"
    unlink "$html/$tool/extjs"
    sed -i -e 's|="extjs/|="../../extjs/|g' -e 's|="font-awesome/|="../../fontawesome/|g' \
        -e 's|="/fontawesome/|="../../fontawesome/|g' -e 's|="/widgettoolkit/|="../../widgettoolkit/|g' "$html/$tool/index.html"
done
unlink "$html/lto-barcode/font-awesome"
find "$share/javascript/extjs" -type f \( -name '*-debug*.js' -o -name '*-debug*.css' -o -name '*.scss' \) -delete
rm -f -- "$share/javascript/font-awesome" "$share/fonts-font-awesome/scss"
while IFS= read -r -d '' link; do
    resolved=$(readlink -f -- "$link" || true)
    if [[ $resolved == "$share/"* && -e $resolved ]]; then
        rm -- "$link"
        cp -aL -- "$resolved" "$link"
    else
        rm -- "$link"
    fi
done < <(find "$share" -type l -print0)
