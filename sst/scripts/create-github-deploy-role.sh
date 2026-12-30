#!/usr/bin/env bash
# One-off, idempotent: lets GitHub Actions deploy this repo to AWS without stored keys (OIDC). Creates:
#   1. GitHub environments: `sit` (sit-* tags only) and `prod` (release-* tags only, owner approval)
#   2. the IAM role `chrisiveson-github-deploy`, assumable only by jobs running in those environments
#   3. the repository variable AWS_DEPLOY_ROLE_ARN read by .github/workflows/deploy.yml
# Environments come first, so the role never trusts one that has no tag restriction.
# Kept outside SST: the app must not manage the credentials that deploy it.
#
# Usage: sst/scripts/create-github-deploy-role.sh   (needs admin AWS credentials and an authenticated `gh`)
set -euo pipefail

export AWS_PAGER=""
OWNER="chrisivo"
REPO="${OWNER}/portfolio-website"
ROLE_NAME="chrisiveson-github-deploy"
PROVIDER_HOST="token.actions.githubusercontent.com"

account=$(aws sts get-caller-identity --query Account --output text)
provider_arn="arn:aws:iam::${account}:oidc-provider/${PROVIDER_HOST}"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$provider_arn" >/dev/null

owner_id=$(gh api "users/${OWNER}" --jq .id)

create_environment() {
  local env="$1" pattern="$2" reviewers="$3"
  jq -n --argjson reviewers "$reviewers" '{
    reviewers: $reviewers,
    prevent_self_review: false,
    deployment_branch_policy: {protected_branches: false, custom_branch_policies: true}
  }' | gh api -X PUT "repos/${REPO}/environments/${env}" --input - >/dev/null
  local existing
  existing=$(gh api "repos/${REPO}/environments/${env}/deployment-branch-policies" \
    --jq ".branch_policies[] | select(.type == \"tag\" and .name == \"${pattern}\") | .id")
  if [ -z "$existing" ]; then
    gh api -X POST "repos/${REPO}/environments/${env}/deployment-branch-policies" \
      -f name="$pattern" -f type=tag >/dev/null
  fi
  echo "Environment ${env}: tags ${pattern}"
}

create_environment sit 'sit-*' '[]'
create_environment prod 'release-*' "[{\"type\": \"User\", \"id\": ${owner_id}}]"

# Ask GitHub for the subject prefix: repos on the immutable format include owner/repo ids.
sub_prefix=$(gh api "repos/${REPO}/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty')
sub_prefix=${sub_prefix:-"repo:${REPO}"}

# A job that names an environment gets an `environment:` subject, never a `ref:refs/tags/` one.
trust=$(jq -n --arg provider "$provider_arn" --arg host "$PROVIDER_HOST" --arg sub "$sub_prefix" '{
  Version: "2012-10-17",
  Statement: [{
    Effect: "Allow",
    Principal: {Federated: $provider},
    Action: "sts:AssumeRoleWithWebIdentity",
    Condition: {StringEquals: {
      ($host + ":aud"): "sts.amazonaws.com",
      ($host + ":sub"): [$sub + ":environment:sit", $sub + ":environment:prod"]
    }}
  }]
}')

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name "$ROLE_NAME" --policy-document "$trust"
  echo "Updated trust policy on $ROLE_NAME"
else
  aws iam create-role --role-name "$ROLE_NAME" --assume-role-policy-document "$trust" \
    --description "GitHub Actions deploys for ${REPO} (SST v4)" --max-session-duration 3600 >/dev/null
  echo "Created role $ROLE_NAME"
fi

# PowerUserAccess covers everything SST needs except IAM, which is limited to this app's names.
# ChrisIvesonSite*: roles whose logical names are too long for SST to prefix with app and stage.
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn arn:aws:iam::aws:policy/PowerUserAccess
aws iam put-role-policy --role-name "$ROLE_NAME" --policy-name chrisiveson-iam --policy-document "$(
  jq -n --arg a "$account" '{
    Version: "2012-10-17",
    Statement: [
      {
        Effect: "Allow",
        Action: "iam:*",
        Resource: ["role/chrisiveson-*", "policy/chrisiveson-*", "role/ChrisIvesonSite*"]
          | map("arn:aws:iam::" + $a + ":" + .)
      },
      {
        Sid: "NoSelfEscalation",
        Effect: "Deny",
        Action: "iam:*",
        Resource: ("arn:aws:iam::" + $a + ":role/chrisiveson-github-deploy")
      }
    ]
  }'
)"

role_arn=$(aws iam get-role --role-name "$ROLE_NAME" --query Role.Arn --output text)
gh variable set AWS_DEPLOY_ROLE_ARN --repo "$REPO" --body "$role_arn"
echo "Set repository variable AWS_DEPLOY_ROLE_ARN"
