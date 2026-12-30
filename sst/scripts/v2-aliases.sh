#!/usr/bin/env bash
# TEMPORARY (#chrisiveson-sst-upgrade G3/G4; delete in H5). Moves the live domain off, or back onto, the two
# SST v2 CloudFront distributions. `strip` takes chrisiveson.com OFFLINE until v4 is deployed with its domain.
#
# Usage: sst/scripts/v2-aliases.sh strip|restore
set -euo pipefail

export AWS_PAGER=""
HOSTED_ZONE_ID="Z023649619AR106WK3FB4"
CLOUDFRONT_ZONE_ID="Z2FDTNDATAQYW2" # the same for every CloudFront distribution
DISTRIBUTIONS="E2RQEMSV2P0PS1:chrisiveson.com E2VLX6V4UJR2XP:www.chrisiveson.com"
backup_dir="$HOME/.config/chrisiveson"

action="${1:-}"
case "$action" in
  strip | restore) ;;
  *) echo "Usage: $0 strip|restore" >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# set_aliases <distribution id> <Aliases JSON>
set_aliases() {
  local id="$1" aliases="$2" etag
  aws cloudfront get-distribution-config --id "$id" --output json >"$tmp/$id.json"
  etag=$(jq -r .ETag "$tmp/$id.json")
  jq --argjson aliases "$aliases" '.DistributionConfig | .Aliases = $aliases' "$tmp/$id.json" >"$tmp/$id.new.json"
  aws cloudfront update-distribution --id "$id" --if-match "$etag" \
    --distribution-config "file://$tmp/$id.new.json" >/dev/null
}

if [ "$action" = "strip" ]; then
  mkdir -p "$backup_dir"
  # Back both up before changing either.
  for entry in $DISTRIBUTIONS; do
    id="${entry%%:*}" domain="${entry#*:}"
    backup="$backup_dir/v2-$id.json"
    if [ ! -s "$backup" ]; then
      aws cloudfront get-distribution-config --id "$id" --output json >"$tmp/backup.json"
      mv "$tmp/backup.json" "$backup"
    fi
    jq -e --arg d "$domain" '.DistributionConfig.Aliases.Items | index($d) != null' "$backup" >/dev/null ||
      { echo "Backup $backup does not hold the alias $domain. Stopping." >&2; exit 1; }
  done
  for entry in $DISTRIBUTIONS; do
    set_aliases "${entry%%:*}" '{"Quantity": 0}'
    echo "Removed ${entry#*:} from ${entry%%:*}"
  done
else
  for entry in $DISTRIBUTIONS; do
    [ -s "$backup_dir/v2-${entry%%:*}.json" ] || { echo "No backup for ${entry%%:*}." >&2; exit 1; }
  done
  for entry in $DISTRIBUTIONS; do
    id="${entry%%:*}" domain="${entry#*:}"
    set_aliases "$id" "$(jq -c .DistributionConfig.Aliases "$backup_dir/v2-$id.json")"
    target=$(aws cloudfront get-distribution --id "$id" --query Distribution.DomainName --output text)
    jq -n --arg name "$domain" --arg target "$target" --arg zone "$CLOUDFRONT_ZONE_ID" '{
      Changes: [("A", "AAAA") as $type | {
        Action: "UPSERT",
        ResourceRecordSet: {
          Name: $name, Type: $type,
          AliasTarget: {HostedZoneId: $zone, DNSName: $target, EvaluateTargetHealth: false}
        }
      }]
    }' >"$tmp/dns.json"
    aws route53 change-resource-record-sets --hosted-zone-id "$HOSTED_ZONE_ID" \
      --change-batch "file://$tmp/dns.json" >/dev/null
    echo "Restored $domain to $id"
  done
fi

for entry in $DISTRIBUTIONS; do
  echo "Waiting for ${entry%%:*} to finish deploying..."
  aws cloudfront wait distribution-deployed --id "${entry%%:*}"
done
echo "Done."
