#!/usr/bin/env bash
# Builds the Shirudo payload a zone initrd carries, signed with the operator's keys.
#
#   make-bundle.sh --shirudo <checkout> --target <static shirudo-target>
#                  --keys <dir outside any repo> --out <dir>
#
# Keys: <keys>/bpf and <keys>/config each hold an ML-DSA-87 signing_key.pem
# and cert.der from `shirudo genkey`. They are created on the first run and
# never leave the operator host. The payload holds public material only.
set -euo pipefail

log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() { log "error: $*"; exit 1; }

SHIRUDO="" TARGET="" KEYS="" OUT=""
while [ $# -gt 0 ]; do
	case "$1" in
	--shirudo) SHIRUDO="$2"; shift 2 ;;
	--target) TARGET="$2"; shift 2 ;;
	--keys) KEYS="$2"; shift 2 ;;
	--out) OUT="$2"; shift 2 ;;
	*) die "unknown argument $1" ;;
	esac
done
[ -x "$SHIRUDO/shirudo" ] || die "--shirudo must be a built checkout"
[ -x "$TARGET" ] || die "--target must be the static target binary"
[ -n "$KEYS" ] && [ -n "$OUT" ] || die "--keys and --out are required"
case "$(realpath -m "$KEYS")" in
"$(realpath -m "$OUT")"*) die "--keys must not be inside --out" ;;
esac

export PATH="$SHIRUDO:$SHIRUDO/tools/shirudo-build:$SHIRUDO/tools/gen-image:$PATH"
export SHIRUDO_BUILD="$SHIRUDO/tools/shirudo-build/shirudo-build"

umask 077
for k in bpf config; do
	if [ ! -s "$KEYS/$k/signing_key.pem" ]; then
		log "generating the $k key"
		mkdir -p "$KEYS/$k"
		shirudo genkey --keys-dir "$KEYS/$k"
	fi
done

rm -rf "$OUT"
mkdir -p "$OUT/work" "$OUT/payload/bin" "$OUT/payload/etc/shirudo/keys" "$OUT/payload/images"
W="$OUT/work"

mkdir -p "$W/config-root/etc/shirudo"
printf 'eventlog.max_bytes = 0\n' >"$W/config-root/etc/shirudo/shirudo.conf"
(cd "$W" && shirudo-gen-image --source config-root --output initial \
	--keys-dir "$KEYS/config" --kind config)
shirudo image verify "$W/initial" --cert "$KEYS/config/cert.der" >/dev/null

cat >"$W/runtime.conf" <<CONF
config.image = /var/lib/shirudo/images/initial
config.verification_key = /run/shirudo/runtime/etc/shirudo/config-cert.der
config.pcr = 14
tpm.tcti = device:/dev/tpmrm0
CONF
(cd "$W" && shirudo-gen-runtime --binary "$TARGET" --bootstrap-conf runtime.conf \
	--cert "$KEYS/bpf/cert.der" --config-cert "$KEYS/config/cert.der" \
	--output runtime --keys-dir "$KEYS/config" --unit-output runtime-service.conf) \
	>"$W/runtime.stdout" 2>"$W/runtime.stderr"
ROOT_HASH="$(tr -d '\n' <"$W/runtime.roothash")"
[[ "$ROOT_HASH" =~ ^[0-9a-f]{64}$ ]] || die "bad runtime root hash"

install -m 0755 "$TARGET" "$OUT/payload/bin/shirudo"
install -m 0644 "$KEYS/bpf/cert.der" "$OUT/payload/etc/shirudo/keys/cert.der"
printf 'runtime.image = /var/lib/shirudo/images/runtime\nruntime.root_hash = %s\n' "$ROOT_HASH" \
	>"$OUT/payload/etc/shirudo/shirudo.conf"
chmod 0600 "$OUT/payload/etc/shirudo/shirudo.conf"
for f in runtime.img runtime.verity runtime.roothash initial.img initial.verity initial.roothash initial.p7s; do
	install -m 0600 "$W/$f" "$OUT/payload/images/$f"
done

# Text files must hold no PEM private key, and no file may be a key file.
if grep -rlI -e '-----BEGIN .*PRIVATE KEY-----' "$OUT/payload" >/dev/null 2>&1; then
	die "a private key ended up in the payload"
fi
while IFS= read -r -d '' f; do
	for k in "$KEYS"/*/signing_key.pem; do
		cmp -s "$f" "$k" && die "$f is a signing key"
	done
done < <(find "$OUT/payload" -type f -print0)
(cd "$OUT/payload" && find . -type f -print0 | sort -z | xargs -0 sha256sum) >"$OUT/payload.sha256"
log "payload: $OUT/payload (runtime root hash $ROOT_HASH)"
