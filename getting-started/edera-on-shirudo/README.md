# Shirudo on EderaON

Scripts for preparing an [EderaON](https://on.edera.dev) KVM host to run
[Shirudo](https://github.com/shirudo-dev/shirudo) zones. The full walkthrough,
including enabling the feature and the known limitations, is on the
[Shirudo page](https://on.edera.dev/shirudo/).

Shirudo is a preview feature. It works only with the KVM backend.

## setup-host.sh

Installs swtpm, lets swtpm's AppArmor profile use Edera's per-zone TPM
directories, and configures a host-local CA that signs each zone TPM's
endorsement key certificate. Run it once, as root.

```bash
sudo ./scripts/setup-host.sh
```

## make-bundle.sh

Builds the Shirudo payload a zone initrd carries, signed with your keys. Run it
on the machine that holds your signing keys, which does not have to be the
Edera host.

First build Shirudo at the revision Edera tested, following Shirudo's own build
requirements:

```bash
git clone https://github.com/shirudo-dev/shirudo.git && cd shirudo
git checkout 56880c40c8c97d30043849d321ad21d04fe89f6d
make -j"$(nproc)" && make -j"$(nproc)" shirudo-build
make -j"$(nproc)" target-deps && make -j"$(nproc)" shirudo-target
```

Then build the payload:

```bash
./scripts/make-bundle.sh --shirudo <shirudo checkout> --target <shirudo checkout>/shirudo-target \
  --keys ~/shirudo-keys --out ~/shirudo-bundle
```

The BPF and config signing keys are created under `--keys` on the first run.
Keep them off the Edera host. The payload holds only certificates, and the
script refuses to build one that contains a private key.

## make-initrd.sh

Adds the payload to the zone initrd Edera installed on the host, imports the
result into Edera's image cache and prints its digest. Run it on the Edera
host, as root, with Docker and `jq` installed.

```bash
sudo ./scripts/make-initrd.sh --payload ~/shirudo-bundle/payload --name localhost/shirudo/zone-initrd:1
```

The initrd carries the zone agent from the installed Edera release. Rebuild it
after every Edera upgrade, and replace its digest in `shirudo-initrds` in
`daemon.toml`.
