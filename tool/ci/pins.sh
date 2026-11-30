# shellcheck shell=bash
# The versions and checksums the CI scripts download (decision log: Releases).
# Sourced by lib.sh; values only. GitHub's hosted runner images cannot be
# pinned.
# shellcheck disable=SC2034

# Raising FLUTTER_VERSION means updating both Flutter checksums.
# https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz
# (about 1.52 GB), sha256 from releases_linux.json.
# 3.47.9 (the earlier pin): 25ed8c3c29d51a7353f2a944310b478af8214920639524b19c50a19e6c044c5a
FLUTTER_VERSION=3.50.1
FLUTTER_LINUX_SHA256=4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678

# https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/flutter_macos_arm64_${FLUTTER_VERSION}-stable.zip
# (GitHub's macOS runners), sha256 from releases_macos.json.
# 3.47.9 (the earlier pin): 6545b85938745dc5070e9faf2adf70233c1811009d87fe6d27bfcda5a04b7698
FLUTTER_MACOS_ARM64_SHA256=872883d49965e0cc1d8e477d2d87f2f45930d13f94b34889e53783586f04c715

# https://github.com/google/osv-scanner/releases/download/v${OSV_SCANNER_VERSION}/osv-scanner_<os>_<arch>
OSV_SCANNER_VERSION=2.7.0
OSV_SCANNER_LINUX_AMD64_SHA256=160c6253e2922e9e0a6a9771c5c4c40a4b3c6090b34a3cdd5e80c96cc2e4218b
OSV_SCANNER_DARWIN_ARM64_SHA256=d4926ef8da134332543be276dff157e4c170f99ad91fc48e89448a8816bdf70b

# The workflow "Crowdin" (tool/ci/crowdin_sync.sh): Crowdin's CLI, a
# self-contained binary without Java since 5.0.0.
# https://github.com/crowdin/crowdin-cli/releases/download/${CROWDIN_CLI_VERSION}/crowdin-linux-x64
# (about 83 MB), sha256 from that release's crowdin-cli_checksums.sha256.
CROWDIN_CLI_VERSION=5.6.0
CROWDIN_CLI_LINUX_X64_SHA256=cce779df4046a10e8728b4f5ba873e882ab3e1ba4ee7b9d766e2bfa1240ddfcc
