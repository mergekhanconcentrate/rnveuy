> 📡 **free trading signals — daily picks** · [open →](https://194-242-56-10.sslip.io/m/gh)

# JcaTrace

Magisk module that inserts a logging JCA provider (`FAKE_SC`) at position 1 in the apps you choose. Calls to `getInstance("...")` that don’t specify a provider then go through that provider and dump keys / IVs / plaintext to logcat (`FAKESC:`, `JCATrace`).

The provider is built from pinned upstream [SpongyCastle](https://github.com/rtyley/spongycastle) 1.58 (`sc-v1.58.0.0`) plus a single tracked logging patch, `patches/spongycastle-1.58-fakesc-logging.patch`, which instruments 11 crypto classes (EC/RSA key generation and signing, ECDH, HMAC, symmetric ciphers, the BC keystore). `build-module.sh` fetches that source, applies the patch, and compiles it — there is no prebuilt jar and no post-build `.class` swap, so the one patch file is the complete diff of what we log versus stock SpongyCastle. The logging scheme and injection idea come from [PatchedSpongyCastle](https://github.com/darvincisec/PatchedSpongyCastle) and [InjectFakeSecurityProvider](https://github.com/darvincisec/InjectFakeSecurityProvider); nothing in the target APK is patched.

## Build

Needs Java 17, d8, android.jar, NDK, python3, zip, and `patch` (to apply the logging patch). The first build downloads the SpongyCastle source tarball into `third_party/` and caches it. apktool only if you are not using `--provider-only`.

```bash
./build-module.sh --provider-only
```

Zip lands in `out/jcacryptotracer-v0.0.2.zip`.

## Install

1. Magisk → install the zip. Enable Zygisk. Reboot.
2. Module Action button (or the **JcaTrace** app) to pick packages, or:

```bash
adb shell su -c "echo com.example.app >> /data/adb/modules/jcacryptotracer/config/targets"
```

3. Watch:

```bash
# Key bytes are ANSI-colored in the message itself, so a plain logcat
# already separates them:
#   white on red     private keys / EC scalars
#   white on magenta ECDH shared secrets
#   black on yellow  AES keys, generated raw keys, keystore passwords
#   white on blue    HMAC keys
#   black on cyan    public keys

adb logcat | grep --color=never -E 'FAKESC:|JCATrace'

# or with the bundled highlighter (same palette; --only drops unrelated lines):

python3 tools/logcat-color.py            # spawns adb logcat itself
python3 tools/logcat-color.py --only     # only FAKESC/JCATrace lines
python3 tools/logcat-color.py --color    # force color even when piping through tee
adb logcat | python3 tools/logcat-color.py   # stdin mode, e.g. after grep
```

`config/targets` matches a package, a `package:subprocess`, and a `package.suffix` (so a single entry also covers related processes that run under a suffixed package name). The JcaTrace app lists those processes on their own, because some apps run crypto in a separate process rather than the main package process.

Calls that name a provider (`AndroidKeyStore`, `GmsCore_OpenSSL`, …) or go through native crypto are not logged. SpongyCastle 1.58 has no X25519/EdDSA.

---

**📡 free trading signals — daily picks** → https://194-242-56-10.sslip.io/m/gh
