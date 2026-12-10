#!/usr/bin/env bash
# Starts Mavae's FortiGate practice network on millitop-host (safe to run again: a running lab
# is left alone; a stopped one is started without rebuilding, so the FortiGate keeps its license).
set -euo pipefail
DIR="$HOME/mavae-labs/topologies/fortigate"
TOPO="$DIR/fortigate.clab.yml"
CLAB=(containerlab); id -nG | grep -qw clab_admins || CLAB=(sudo containerlab)

say() { printf '\n== %s\n' "$*"; }
[ -f "$TOPO" ] || { echo "STOP: $TOPO is missing (the Windows command copies it)."; exit 1; }

if docker inspect clab-mavae-fgt-fgt >/dev/null 2>&1; then
  say "The lab already exists; starting any stopped devices (no rebuild)"
  for c in $(docker ps -a --filter "label=containerlab=mavae-fgt" --format '{{.Names}}'); do
    docker start "$c" >/dev/null && echo "  $c running"
  done
else
  say "Checking the lab network range is free"
  if ip -4 route | grep -q '^172\.31\.250\.'; then
    echo "STOP: 172.31.250.0/24 is already used on this host. Tell Claude so the lab gets another range."; exit 1
  fi
  say "Deploying the lab (first time)"
  cd "$DIR" && "${CLAB[@]}" deploy -t "$TOPO"
fi

say "Waiting for the FortiGate to boot (about 2 minutes)"
for i in $(seq 1 60); do
  h="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' clab-mavae-fgt-fgt 2>/dev/null || echo missing)"
  [ "$h" = "healthy" ] && break
  sleep 5
done
echo "FortiGate status: ${h:-unknown}"

say "Quick checks"
docker exec clab-mavae-fgt-r1 vtysh -c 'show ip route' | grep -E '^[CSK]' || true
docker exec clab-mavae-fgt-pc2 ping -c 2 -W 2 100.64.0.1 >/dev/null && echo "pc2 can reach the provider router r1: OK" || echo "pc2 -> r1 ping failed"

say "Done"
echo "FortiGate management address: 172.31.250.10 (from millitop-host: ssh admin@172.31.250.10, password: admin)"
