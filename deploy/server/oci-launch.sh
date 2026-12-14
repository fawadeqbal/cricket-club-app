#!/usr/bin/env bash
# Creates the cricket server on Oracle Cloud from Cloud Shell (Console →
# Developer tools → Cloud Shell, where the oci CLI is already signed in),
# and keeps retrying while Oracle answers "Out of capacity", which is common
# for the free Ampere shape.
#   SSH_KEY='ssh-rsa AAAA... name' bash oci-launch.sh
# Makes (or reuses, by name): VCN cricket-vcn with an internet gateway, the
# ports in the security list (see README.md), public subnet cricket-public,
# and instance cricket-server (Ubuntu 24.04, VM.Standard.A1.Flex) whose first
# boot runs cloud-init.sh. Everything stays within the Always Free limits.
set -euo pipefail
OCPUS=${OCPUS:-2}
MEMORY_GB=${MEMORY_GB:-12}
# Every other try asks for this smaller size, which Oracle has more often.
# Grow it later: instance → Edit → Shape (a reboot).
SMALL_OCPUS=${SMALL_OCPUS:-1}
SMALL_MEMORY_GB=${SMALL_MEMORY_GB:-6}
# The free 200 GB of block storage counts every boot volume. 150 GB leaves
# room for a free Micro VM's 47 GB; use BOOT_GB=200 if this is the only VM.
BOOT_GB=${BOOT_GB:-150}
NAME=${NAME:-cricket-server}
BRANCH=${BRANCH:-main}
RETRY_S=${RETRY_S:-60}
SSH_KEY=${SSH_KEY:?Set SSH_KEY to the public key (ssh-rsa ... or ssh-ed25519 ...)}
RAW=https://raw.githubusercontent.com/fawadeqbal/cricket-club-app/$BRANCH/deploy/server
T=${OCI_TENANCY:-$(awk -F= '/^tenancy/{gsub(/ /,"",$2); print $2; exit}' "${OCI_CLI_CONFIG_FILE:-/etc/oci/config}" 2>/dev/null || true)}
[ -n "$T" ] || { echo "Can't tell the tenancy: run this in Oracle Cloud Shell, or set OCI_TENANCY" >&2; exit 1; }
say() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*"; }
q() { "$@" 2>/dev/null || true; }   # lookups: empty when nothing matches

work=$(mktemp -d)
printf '%s\n' "$SSH_KEY" > "$work/key.pub"
curl -fsSL "$RAW/cloud-init.sh" | sed "s|^BRANCH=main$|BRANCH=$BRANCH|" > "$work/user-data.sh"
grep -q "^BRANCH=$BRANCH$" "$work/user-data.sh" || { echo "cloud-init.sh didn't download" >&2; exit 1; }

AD=$(oci iam availability-domain list --compartment-id "$T" --query 'data[0].name' --raw-output)
say "tenancy ok, $AD"

existing=$(q oci compute instance list --compartment-id "$T" --display-name "$NAME" --lifecycle-state RUNNING --query 'data[0].id' --raw-output)
[ -z "$existing" ] && existing=$(q oci compute instance list --compartment-id "$T" --display-name "$NAME" --lifecycle-state PROVISIONING --query 'data[0].id' --raw-output)
if [ -n "$existing" ]; then say "$NAME already exists: $existing"; INSTANCE=$existing; fi

if [ -z "${INSTANCE:-}" ]; then
  VCN=$(q oci network vcn list --compartment-id "$T" --display-name cricket-vcn --lifecycle-state AVAILABLE --query 'data[0].id' --raw-output)
  if [ -z "$VCN" ]; then
    VCN=$(oci network vcn create --compartment-id "$T" --cidr-blocks '["10.0.0.0/16"]' --display-name cricket-vcn \
      --dns-label cricketvcn --wait-for-state AVAILABLE --query 'data.id' --raw-output 2>/dev/null)
    say "made VCN cricket-vcn"
  fi
  IGW=$(q oci network internet-gateway list --compartment-id "$T" --vcn-id "$VCN" --query 'data[0].id' --raw-output)
  if [ -z "$IGW" ]; then
    IGW=$(oci network internet-gateway create --compartment-id "$T" --vcn-id "$VCN" --is-enabled true \
      --display-name cricket-igw --wait-for-state AVAILABLE --query 'data.id' --raw-output 2>/dev/null)
    say "made internet gateway"
  fi
  RT=$(oci network vcn get --vcn-id "$VCN" --query 'data."default-route-table-id"' --raw-output)
  oci network route-table update --rt-id "$RT" --force \
    --route-rules "[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$IGW\"}]" >/dev/null
  SL=$(oci network vcn get --vcn-id "$VCN" --query 'data."default-security-list-id"' --raw-output)
  tcp() { printf '{"source":"0.0.0.0/0","protocol":"6","isStateless":false,"tcpOptions":{"destinationPortRange":{"min":%s,"max":%s}}}' "$1" "$1"; }
  udp() { printf '{"source":"0.0.0.0/0","protocol":"17","isStateless":false,"udpOptions":{"destinationPortRange":{"min":%s,"max":%s}}}' "$1" "$1"; }
  cat > "$work/ingress.json" <<JSON
[$(tcp 22), $(tcp 80), $(tcp 443), $(udp 443), $(tcp 1935), $(tcp 8189), $(udp 8189),
 {"source":"0.0.0.0/0","protocol":"1","isStateless":false,"icmpOptions":{"type":3,"code":4}},
 {"source":"10.0.0.0/16","protocol":"1","isStateless":false,"icmpOptions":{"type":3}}]
JSON
  oci network security-list update --security-list-id "$SL" --force \
    --ingress-security-rules "file://$work/ingress.json" >/dev/null
  say "ports open: tcp 22 80 443 1935 8189, udp 443 8189"
  SUBNET=$(q oci network subnet list --compartment-id "$T" --vcn-id "$VCN" --display-name cricket-public --query 'data[0].id' --raw-output)
  if [ -z "$SUBNET" ]; then
    SUBNET=$(oci network subnet create --compartment-id "$T" --vcn-id "$VCN" --cidr-block 10.0.0.0/24 \
      --display-name cricket-public --dns-label public --prohibit-public-ip-on-vnic false \
      --wait-for-state AVAILABLE --query 'data.id' --raw-output 2>/dev/null)
    say "made public subnet"
  fi
  IMAGE=$(oci compute image list --compartment-id "$T" --operating-system "Canonical Ubuntu" --operating-system-version "24.04" \
    --shape VM.Standard.A1.Flex --sort-by TIMECREATED --sort-order DESC --all \
    --query 'data[?!contains("display-name", `Minimal`)] | [0].id' --raw-output)
  say "image $(oci compute image get --image-id "$IMAGE" --query 'data."display-name"' --raw-output)"

  try=0
  while :; do
    try=$((try + 1))
    if [ $((try % 2)) = 1 ] || [ "$SMALL_OCPUS" = 0 ]; then o=$OCPUS; m=$MEMORY_GB; else o=$SMALL_OCPUS; m=$SMALL_MEMORY_GB; fi
    # --no-retry: the CLI would otherwise retry "out of capacity" (a 500) for minutes per try.
    if out=$(oci --no-retry compute instance launch --availability-domain "$AD" --compartment-id "$T" \
        --shape VM.Standard.A1.Flex --shape-config "{\"ocpus\":$o,\"memoryInGBs\":$m}" \
        --image-id "$IMAGE" --subnet-id "$SUBNET" --assign-public-ip true \
        --display-name "$NAME" --hostname-label cricket --boot-volume-size-in-gbs "$BOOT_GB" \
        --ssh-authorized-keys-file "$work/key.pub" --user-data-file "$work/user-data.sh" \
        --query 'data.id' --raw-output 2>"$work/err"); then
      INSTANCE=$out
      say "try $try: created $INSTANCE ($o OCPU, $m GB)"
      break
    fi
    msg=$(grep -oE '"message": "[^"]*"' "$work/err" | head -1 | cut -d'"' -f4)
    code=$(grep -oE '"code": "[^"]*"' "$work/err" | head -1 | cut -d'"' -f4)
    if grep -qiE 'out of (host )?capacity' "$work/err"; then
      say "try $try ($o OCPU/$m GB): Oracle is out of free Ampere capacity, trying again in ${RETRY_S}s"
    elif [ "$code" = TooManyRequests ] || grep -q '"status": 429' "$work/err"; then
      say "try $try: Oracle says too many requests, waiting longer"; sleep "$RETRY_S"
    elif [ "$code" = InternalError ] || grep -q '"status": 50[0-9]' "$work/err"; then
      say "try $try: Oracle error ($code: $msg), trying again in ${RETRY_S}s"
    else
      say "try $try: stopped, Oracle said: $code: $msg"
      cat "$work/err" >&2; exit 1
    fi
    sleep "$RETRY_S"
  done
fi

say "waiting for it to run"
oci compute instance get --instance-id "$INSTANCE" --wait-for-state RUNNING --max-wait-seconds 900 >/dev/null 2>&1 || true
IP=$(oci compute instance list-vnics --instance-id "$INSTANCE" --query 'data[0]."public-ip"' --raw-output)
dashed=${IP//./-}
say "RUNNING. Public IP: $IP"
echo "SSH:   ssh -i <private key> ubuntu@$IP"
echo "Setup log (about 10 minutes): sudo tail -f /var/log/cricket-setup.log"
echo "API:   https://api.$dashed.sslip.io/health"
