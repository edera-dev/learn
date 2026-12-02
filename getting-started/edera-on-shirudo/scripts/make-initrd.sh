#!/usr/bin/env bash
# Builds a Shirudo zone initrd from the zone initrd Edera installed on this host
# plus a payload from make-bundle.sh, and imports it into Edera's image cache.
# Prints the image digest to allowlist in daemon.toml. Run as root.
#
#   make-initrd.sh --payload <dir> --name <image ref> [--base <initrd>]
#
# The initrd carries this host's zone agent, so rebuild it after every Edera
# upgrade and update [kvm] shirudo-initrds.
set -euo pipefail
die() { echo "error: $*" >&2; exit 1; }

BASE=/var/lib/edera/protect/zone/initrd PAYLOAD="" NAME=""
while [ $# -gt 0 ]; do
	case "$1" in
	--base) BASE="$2"; shift 2 ;;
	--payload) PAYLOAD="$2"; shift 2 ;;
	--name) NAME="$2"; shift 2 ;;
	*) die "unknown argument $1" ;;
	esac
done
[ -f "$BASE" ] || die "no zone initrd at $BASE"
[ -x "$PAYLOAD/bin/shirudo" ] || die "--payload must come from make-bundle.sh"
[ -n "$NAME" ] || die "--name is required, for example localhost/shirudo/zone-initrd:1"
for tool in cpio docker jq protect; do
	command -v "$tool" >/dev/null || die "$tool is required"
done
case "$(uname -m)" in
x86_64) ARCH=amd64 ;;
aarch64) ARCH=arm64 ;;
*) die "unsupported architecture $(uname -m)" ;;
esac

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/tree" "$WORK/oci/var/lib/edera/protect/zone" "$WORK/layout"
(cd "$WORK/tree" && cpio -idm --quiet --no-absolute-filenames <"$BASE")
[ -x "$WORK/tree/init" ] || die "$BASE is not an uncompressed zone initrd"
mkdir -p "$WORK/tree/shirudo"
cp -a "$PAYLOAD/." "$WORK/tree/shirudo/"
(cd "$WORK/tree" && find . | LC_ALL=C sort | cpio -R 0:0 --ignore-devno --renumber-inodes -o -H newc --quiet) \
	>"$WORK/oci/var/lib/edera/protect/zone/initrd"
printf 'FROM scratch\nCOPY var/ /var/\n' >"$WORK/oci/Dockerfile"
docker build -q --platform "linux/$ARCH" -t "$NAME" "$WORK/oci" >/dev/null
docker save "$NAME" | tar -x -C "$WORK/layout"

# Name the image in the archive's index the way `protect image import` expects.
SELECT="[.manifests[] | select((.platform.architecture // \"$ARCH\") == \"$ARCH\")] | first // empty"
DESC="$(jq -c "$SELECT" "$WORK/layout/index.json")"
if [ "$(printf '%s' "$DESC" | jq -r '.mediaType // empty')" = "application/vnd.oci.image.index.v1+json" ]; then
	NESTED="$WORK/layout/blobs/sha256/$(printf '%s' "$DESC" | jq -r '.digest | split(":")[1]')"
	DESC="$(jq -c "$SELECT" "$NESTED")"
fi
[ -n "$DESC" ] || die "no $ARCH image in the docker archive"
DIGEST="$(printf '%s' "$DESC" | jq -r '.digest')"
jq -n --arg ref "$NAME" --argjson desc "$DESC" '{
  schemaVersion: 2,
  mediaType: "application/vnd.oci.image.index.v1+json",
  manifests: [$desc | .annotations["io.containerd.image.name"] = $ref]
}' >"$WORK/layout/index.json"
(cd "$WORK/layout" && tar -cf "$WORK/image.tar" .)
protect image import -s directory -n "$NAME" -d "$DIGEST" -i "$WORK/image.tar" >/dev/null
echo "$NAME $DIGEST"
