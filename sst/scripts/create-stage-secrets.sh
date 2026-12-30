#!/usr/bin/env bash
# Creates chrisiveson-site-secrets-{stage} if missing. Owned OUTSIDE SST: the app only looks it up, so a
# deploy or teardown can never reset hand-entered values.
# Copies the Resend and mail settings from the v2 secret; recaptchaSecretKey is filled in by hand (AWS console).
# Never prints a value and never passes one as a command argument.
#
# Usage: sst/scripts/create-stage-secrets.sh sit|prod
set -euo pipefail

stage="${1:-}"
case "$stage" in
  sit | prod) ;;
  *) echo "Usage: $0 sit|prod" >&2; exit 1 ;;
esac

export AWS_PAGER=""
export AWS_REGION="eu-west-2"
name="chrisiveson-site-secrets-${stage}"
old_name="chrisiveson-nextjs-site-secrets"
placeholder="[ value needed ]"

if err=$(aws secretsmanager describe-secret --secret-id "$name" 2>&1 >/dev/null); then
  echo "$name already exists, left untouched."
elif [[ "$err" == *ResourceNotFoundException* ]]; then
  aws secretsmanager get-secret-value --secret-id "$old_name" --query SecretString --output text |
    jq -ce --arg p "$placeholder" '
      {resendToken, mailFromAddr, mailToAddr}
      | if any(.[]; . == null or . == "") then error("a value is missing from the old secret") else . end
      | . + {recaptchaSecretKey: $p}' |
    aws secretsmanager create-secret --name "$name" \
      --description "chrisiveson.com site secrets (${stage}), owned outside SST" \
      --secret-string file:///dev/stdin >/dev/null
  echo "Created $name."
else
  echo "$err" >&2
  exit 1
fi

echo "Keys still holding a placeholder:"
aws secretsmanager get-secret-value --secret-id "$name" --query SecretString --output text |
  jq -r --arg p "$placeholder" 'to_entries[] | select(.value == $p) | "  " + .key'
