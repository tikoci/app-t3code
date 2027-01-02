#!/bin/sh
# Download the Debian image pinned in debian.sha512 and check it.
#   BUILD_ARCH=arm64 ./fetch-debian.sh <out.qcow2>
# To move the pin, copy both lines from a newer build's SHA512SUMS:
# https://cloud.debian.org/images/cloud/trixie/
set -eu
pin=$(grep -- "-${BUILD_ARCH:-amd64}-" "$(dirname "$0")/debian.sha512")
file=${pin##* } build=$(echo "$pin" | grep -Eo '[0-9]{8}-[0-9]+')
curl -fsSL -o "$1" "https://cloud.debian.org/images/cloud/trixie/$build/$file"
[ "$(openssl sha512 -r < "$1" | cut -d' ' -f1)" = "${pin%% *}" ] || { rm "$1"; echo "$file: wrong checksum" >&2; exit 1; }
echo "$file"
