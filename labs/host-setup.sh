#!/usr/bin/env bash
# Mavae's practice labs: one-time setup on millitop-host.
#   - checks the host can run virtual devices (KVM, Docker)
#   - installs containerlab (https://containerlab.dev) if it is missing
#   - builds the FortiGate container image from the FortiOS KVM image (srl-labs/vrnetlab)
#   - pulls the free router (FRR) and test-PC images
# Safe to run again: finished steps are skipped.
# Expects the FortiOS image at /tmp/fortios-v<version>.qcow2 (copied by the Windows command).
set -euo pipefail

LAB_HOME="$HOME/mavae-labs"
FRR_IMAGE="quay.io/frrouting/frr:10.2.1"
PC_IMAGE="ghcr.io/hellt/network-multitool:latest"

say() { printf '\n== %s\n' "$*"; }
fail() { printf '\nSTOP: %s\n' "$*" >&2; exit 1; }

say "Checking the host"
[ -e /dev/kvm ] || fail "/dev/kvm is missing: this machine can't run virtual machines (turn on virtualization in the BIOS, or nested virtualization if it is itself a VM)."
command -v docker >/dev/null || fail "Docker is not installed."
docker info >/dev/null 2>&1 || fail "Docker is installed but this user can't use it (add the user to the docker group, then log in again)."
for tool in git make curl; do
  command -v "$tool" >/dev/null || { say "Installing $tool"; sudo apt-get update -qq && sudo apt-get install -y -qq "$tool"; }
done
echo "KVM, Docker, git, make and curl: OK"
echo "CPU cores: $(nproc)  Memory: $(free -g | awk '/Mem:/{print $2}') GB  Free disk in \$HOME: $(df -h "$HOME" | awk 'NR==2{print $4}')"

say "containerlab"
if command -v containerlab >/dev/null; then
  containerlab version | head -3
else
  bash -c "$(curl -sL https://get.containerlab.dev)"
  containerlab version | head -3
fi

# containerlab's admin group lets this user run labs without sudo (takes effect at the next login).
if getent group clab_admins >/dev/null && ! id -nG | grep -qw clab_admins; then
  sudo usermod -aG clab_admins "$USER" && echo "Added $USER to clab_admins (applies from the next login)"
fi

say "FortiGate image"
QCOW="$(ls -1 /tmp/fortios-v*.qcow2 2>/dev/null | head -1 || true)"
mkdir -p "$LAB_HOME"
if docker images --format '{{.Repository}}:{{.Tag}}' | grep -qiE 'fortigate|fortios'; then
  echo "Already built:"; docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -iE 'fortigate|fortios'
  rm -f /tmp/fortios-v*.qcow2
else
  [ -n "$QCOW" ] || fail "No /tmp/fortios-v*.qcow2 found. Run the Windows command again (it copies the image first)."
  if [ ! -d "$LAB_HOME/vrnetlab/.git" ]; then
    git clone --depth 1 https://github.com/srl-labs/vrnetlab.git "$LAB_HOME/vrnetlab"
  fi
  # vrnetlab keeps each platform under its vendor (fortinet/fortigate); find it rather than assume.
  FGT_DIR="$(find "$LAB_HOME/vrnetlab" -maxdepth 3 -type f -name Makefile -path '*fortigate*' -printf '%h\n' | head -1)"
  [ -n "$FGT_DIR" ] || fail "Couldn't find the FortiGate folder in vrnetlab. Paste this output to Claude."
  echo "Using $FGT_DIR"
  cp "$QCOW" "$FGT_DIR/"
  echo "Building (a few minutes)..."
  make -C "$FGT_DIR"
  docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -iE 'fortigate|fortios' || fail "The FortiGate image did not build. Paste the output above to Claude."
  rm -f "$QCOW"
fi

say "Router and test-PC images"
docker pull -q "$FRR_IMAGE"
docker pull -q "$PC_IMAGE"

say "Done"
echo "Images ready:"
docker images --format '  {{.Repository}}:{{.Tag}}  {{.Size}}' | grep -Ei 'fortigate|fortios|frr|multitool'
echo
echo "Next: tell Claude this finished, and paste the lines above."
