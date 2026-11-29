#!/bin/sh
set -eu

# PowerShell 7.7's NuGet tool points to RID packages that are not published.
# Install the official binary release and verify its published checksum instead.
version="$1"
case "$(dpkg --print-architecture)" in
  amd64) arch=x64 ;;
  arm64) arch=arm64 ;;
  *) echo "Unsupported PowerShell architecture" >&2; exit 1 ;;
esac

archive="powershell-${version}-linux-${arch}.tar.gz"
release="https://github.com/PowerShell/PowerShell/releases/download/v${version}"
temp_dir=$(mktemp -d)
trap 'rm -rf "$temp_dir"' EXIT
cd "$temp_dir"
curl -fsSL "${release}/${archive}" -o "$archive"
curl -fsSL "${release}/hashes.sha256" -o hashes.sha256
# The upstream checksum list is UTF-16 with Windows line endings.
iconv -f UTF-16 -t UTF-8 hashes.sha256 | tr -d '\r' | grep " \*${archive}$" > selected.sha256
sha256sum --check selected.sha256
mkdir -p /opt/microsoft/powershell/7
tar -xzf "$archive" -C /opt/microsoft/powershell/7
chmod +x /opt/microsoft/powershell/7/pwsh
ln -s /opt/microsoft/powershell/7/pwsh /usr/local/bin/pwsh
pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion'
