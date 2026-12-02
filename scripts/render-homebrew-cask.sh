#!/usr/bin/env bash
# Renders the phomemo-printer cask for niieani/homebrew-tap.
#
#   scripts/render-homebrew-cask.sh --version 0.1.0 --sha256 HEX --repository niieani/phomemo-cli --output Casks/phomemo-printer.rb
set -euo pipefail

version=""
sha256=""
repository=""
output=""

while (($#)); do
  case "$1" in
    --version) version="${2:?missing version}"; shift 2 ;;
    --sha256) sha256="${2:?missing sha256}"; shift 2 ;;
    --repository) repository="${2:?missing repository}"; shift 2 ;;
    --output) output="${2:?missing output}"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$version" || -z "$sha256" || -z "$repository" || -z "$output" ]]; then
  echo "usage: $0 --version X.Y.Z --sha256 HEX --repository OWNER/REPO --output PATH" >&2
  exit 2
fi
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "casks are published for final releases only; got $version" >&2
  exit 2
fi
if [[ ! "$sha256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "invalid sha256: $sha256" >&2
  exit 2
fi

mkdir -p "$(dirname "$output")"
cat >"$output" <<CASK
cask "phomemo-printer" do
  version "$version"
  sha256 "$sha256"

  url "https://github.com/$repository/releases/download/v#{version}/Phomemo-Printer_#{version}_macOS.zip"
  name "Phomemo Printer"
  desc "Print service and CLI for Phomemo M02 Bluetooth label printers"
  homepage "https://github.com/$repository"

  depends_on macos: ">= :sequoia"

  app "Phomemo Printer.app"
  binary "#{appdir}/Phomemo Printer.app/Contents/MacOS/phomemo-printer"

  zap trash: "~/Library/Application Support/Phomemo Printer"

  caveats <<~EOS
    Open the app once to register its print service as a login item:
      open -a "Phomemo Printer"
    The first print asks for Bluetooth permission for "Phomemo Printer".
    After upgrades the running service restarts itself on the new version.
  EOS
end
CASK
