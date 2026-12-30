#!/usr/bin/env bash
# Run only after stage checked the production signer, package, version and relay digest.
# A public repository's Actions artifacts are readable by signed-in repository readers.
set +x
set -euo pipefail
umask 077
[[ "${SIGN_ONLY:-}" == true && "${SIGNED_SHA256:-}" =~ ^[0-9a-f]{64}$ ]]
[[ "${SIGN_ONLY_PASSPHRASE:-}" =~ ^[0-9a-f]{64}$ ]]
passphrase="$SIGN_ONLY_PASSPHRASE"
unset SIGN_ONLY_PASSPHRASE

apk=app/build/outputs/apk/release/app-release.apk
out="${RUNNER_TEMP:?}/app-release.apk.gpg"
[[ -f "$apk" && ! -L "$apk" && ! -e "$out" && ! -L "$out" ]]
printf '%s  %s\n' "$SIGNED_SHA256" "$apk" | sha256sum --check --status

work="$(mktemp -d "$RUNNER_TEMP/lite-protect.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM
export GNUPGHOME="$work"
opts=(--no-options --batch --no-tty --no-autostart --pinentry-mode loopback --no-symkey-cache --passphrase-fd 0)
printf '%s\n' "$passphrase" | gpg "${opts[@]}" --symmetric --s2k-count 65011712 --cipher-algo AES256 --compress-algo none \
    --output "$work/package.gpg" "$apk"
# Recheck the exact plaintext without creating another unencrypted copy.
digest="$(printf '%s\n' "$passphrase" | gpg "${opts[@]}" --decrypt "$work/package.gpg" | sha256sum)"
unset passphrase
[[ "${digest%% *}" == "$SIGNED_SHA256" ]]
mv -- "$work/package.gpg" "$out"
