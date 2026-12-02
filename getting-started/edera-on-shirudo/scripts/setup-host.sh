#!/usr/bin/env bash
# One-time host setup for Shirudo zones on an EderaON KVM host. Installs swtpm,
# lets the distribution's swtpm AppArmor profile use Edera's per-zone vTPM
# directories, and configures a host-local CA that signs every zone vTPM's EK
# certificate. Run as root.
set -euo pipefail
if ! command -v swtpm >/dev/null || ! command -v swtpm_setup >/dev/null; then
	if command -v apt-get >/dev/null; then
		apt-get update && apt-get install -y swtpm swtpm-tools
	elif command -v dnf >/dev/null; then
		dnf install -y swtpm swtpm-tools
	else
		echo "install swtpm and swtpm-tools, then run this again" >&2
		exit 1
	fi
fi
if [ -f /etc/apparmor.d/usr.bin.swtpm ]; then
	printf '/run/edera/protect/vtpm/ r,\n/run/edera/protect/vtpm/** rwk,\n' \
		>/etc/apparmor.d/local/usr.bin.swtpm
	apparmor_parser -r /etc/apparmor.d/usr.bin.swtpm
fi
# swtpm_localca creates the CA key on first use; it stays root-only on the host.
install -d -m 0755 /etc/edera/protect/vtpm
install -d -m 0700 /var/lib/edera/protect/vtpm-ca
cat >/etc/edera/protect/vtpm/swtpm_setup.conf <<'CONF'
create_certs_tool = /usr/bin/swtpm_localca
create_certs_tool_config = /etc/edera/protect/vtpm/swtpm-localca.conf
create_certs_tool_options = /etc/edera/protect/vtpm/swtpm-localca.options
active_pcr_banks = sha256
rsa_keysize = 2048
CONF
cat >/etc/edera/protect/vtpm/swtpm-localca.conf <<'CONF'
statedir = /var/lib/edera/protect/vtpm-ca
signingkey = /var/lib/edera/protect/vtpm-ca/signkey.pem
issuercert = /var/lib/edera/protect/vtpm-ca/issuercert.pem
certserial = /var/lib/edera/protect/vtpm-ca/certserial
CONF
cat >/etc/edera/protect/vtpm/swtpm-localca.options <<'CONF'
--platform-manufacturer Edera
--platform-version 1
--platform-model edera-zone
CONF
echo "host ready: $(swtpm --version | head -1)"
