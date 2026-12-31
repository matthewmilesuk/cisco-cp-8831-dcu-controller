#!/bin/sh
# Gets the pieces that don't come with ESP-IDF, and checks that they are exactly the ones expected.
set -e
cd "$(dirname "$0")"

get() {     # where, address, checksum
    [ -f "$1/.sum" ] && [ "$(cat "$1/.sum")" = "$3" ] && return
    file=$(mktemp)
    curl -fsSL -o "$file" "$2"
    echo "$3  $file" | sha256sum -c --quiet || { echo "$2 is not what was expected, so it wasn't used."; rm -f "$file"; exit 1; }
    rm -rf "$1"
    mkdir -p "$1"
    case $2 in
        *.zip) python3 -m zipfile -e "$file" "$1" ;;
        *) tar -xzf "$file" -C "$1" --strip-components 1 ;;
    esac
    rm -f "$file"
    echo "$3" > "$1/.sum"
}

# QuickJS-ng, the JavaScript engine. MIT licence.
get components/quickjs/src https://github.com/quickjs-ng/quickjs/archive/refs/tags/v0.10.1.tar.gz 4e917eea3bb6051a0551fdd3aac45199ff705fa08920c15b824a08c5fbb032e4
# littlefs for ESP-IDF, so a power cut can't spoil what is stored. MIT and BSD licences.
get components/littlefs https://components-file.espressif.com/components/joltwallet/littlefs/1.23.4/joltwallet__littlefs-v1.23.4.zip 3b09a6915d6e4fb2618c3869516237a6f197fd8c0f0273906a6ff8752d0a69d0
# Monocypher, for checking who signed an update. Public domain.
get components/monocypher/src https://github.com/LoupVaillant/Monocypher/archive/refs/tags/4.0.2.tar.gz bc1ca30b1b2654e4e7daf2492c0d204200e55137f23fda6b7142fd7d523bd6b4
# Nayuki's QR code generator, for the picture that a phone's camera reads. MIT licence.
get components/qrcodegen/src https://github.com/nayuki/QR-Code-generator/archive/refs/tags/v1.8.0.tar.gz 2ec0a4d33d6f521c942eeaf473d42d5fe139abcfa57d2beffe10c5cf7d34ae60
echo "Ready"
