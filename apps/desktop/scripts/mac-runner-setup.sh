#!/bin/zsh
# Yorin desktop: makes this Mac a GitHub self-hosted runner (label "yorin-mac") for desktop releases.
# Run in the Terminal app:  zsh apps/desktop/scripts/mac-runner-setup.sh
# You paste the registration token from GitHub when asked; it is never stored in the repo.
set -euo pipefail

DIR="$HOME/actions-runner-yorin"
REPO_URL="https://github.com/yorinapp/yorin"

echo "1/5  Checking the build tools this Mac already has"
command -v xcode-select >/dev/null && xcode-select -p >/dev/null || { echo "Install Xcode command line tools first: xcode-select --install"; exit 1; }
[[ -x "$HOME/.cargo/bin/cargo" ]] || { echo "Rust missing: install from https://rustup.rs and run this again"; exit 1; }
NODE_BIN=$(ls -d "$HOME"/.nvm/versions/node/v2*/bin 2>/dev/null | tail -1)
[[ -n "$NODE_BIN" ]] || NODE_BIN=$(dirname "$(command -v node 2>/dev/null || echo /opt/homebrew/bin/node)")
[[ -x "$NODE_BIN/node" ]] || { echo "Node 24+ missing: brew install node, then run this again"; exit 1; }
"$HOME/.cargo/bin/rustup" target add x86_64-apple-darwin aarch64-apple-darwin >/dev/null
echo "     Rust, Node ($("$NODE_BIN/node" --version)) and Xcode tools are ready."

echo "2/5  Downloading the GitHub runner"
VER=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -1)
mkdir -p "$DIR" && cd "$DIR"
if [[ ! -f ./config.sh ]]; then
  curl -fsSL -o runner.tar.gz "https://github.com/actions/runner/releases/download/v$VER/actions-runner-osx-arm64-$VER.tar.gz"
  tar xzf runner.tar.gz && rm runner.tar.gz
fi

echo "3/5  Registering it with GitHub"
echo "     On GitHub: yorinapp/yorin > Settings > Actions > Runners > New self-hosted runner > macOS."
echo "     Copy ONLY the token from the './config.sh --url ... --token XXXX' line."
read -rs "TOKEN?     Paste the token (hidden) and press Enter: "; echo
./config.sh --unattended --url "$REPO_URL" --token "$TOKEN" --name "$(scutil --get ComputerName)-yorin" --labels yorin-mac --work _work --replace
unset TOKEN

echo "4/5  Giving the runner the right PATH (Rust, Node, Homebrew)"
echo "$HOME/.cargo/bin:$NODE_BIN:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" > .path

echo "5/5  Installing it as a background service (starts with your login)"
./svc.sh install && ./svc.sh start

echo ""
echo "Done. On GitHub (Settings > Actions > Runners) this Mac should show as Idle with the label yorin-mac."
echo "To remove it later: cd $DIR && ./svc.sh uninstall && ./config.sh remove"
