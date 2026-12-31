#!/usr/bin/env bash
# Idempotent: lets GitHub Actions deploy this repo to AWS without stored keys (OIDC). For each stage, creates:
#   1. a GitHub environment that only accepts that stage's tags: `sit` (sit-*) and `production` (release-*)
#   2. the managed policy `chrisiveson-boundary-{stage}`: the AWS access that stage may ever have
#   3. the IAM role `chrisiveson-github-deploy-{stage}`, assumable only by jobs in that environment
#   4. the environment's AWS_DEPLOY_ROLE_ARN variable, read by .github/workflows/deploy.yml
# The policy is also the permissions boundary of every role the deploy creates (sst/infra/role-boundary.ts), so a
# deploy cannot create a role more powerful than itself. Kept outside SST: the app must not manage its own limits.
#
# The prod environment is not called `prod` on purpose: workflows older than the approval job name `prod`, and no
# role trusts that name, so an old release cannot deploy unapproved.
#
# RE-RUN THIS if a deploy recreates the site's CloudFront KeyValueStore, cache policy or revalidation subscriber. Their
# names hold no stage, so they are looked up below. The symptom is AccessDenied on the new one.
#
# Usage: sst/scripts/create-github-deploy-roles.sh   (needs admin AWS credentials and an authenticated `gh`)
set -euo pipefail

export AWS_PAGER=""
REPO="chrisivo/portfolio-website"
PROVIDER_HOST="token.actions.githubusercontent.com"
REGION="eu-west-2"
HOSTED_ZONE_ID="Z023649619AR106WK3FB4"

account=$(aws sts get-caller-identity --query Account --output text)
provider_arn="arn:aws:iam::${account}:oidc-provider/${PROVIDER_HOST}"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$provider_arn" >/dev/null
bootstrap=$(aws ssm get-parameter --region "$REGION" --name /sst/bootstrap --query Parameter.Value --output text)

# Ask GitHub for the subject prefix: repos on the immutable format include owner/repo ids.
sub_prefix=$(gh api "repos/${REPO}/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty')
sub_prefix=${sub_prefix:-"repo:${REPO}"}

# The revalidation subscriber's name holds no stage, only a code that differs between stages. Find this stage's code by
# tag. Before a stage's first deploy there is none, so all are allowed: re-run this script straight after that deploy.
subscriber_name() { # <stage>
  local base="ChrisIvesonSiteRevalidationEventsSubscriber" code
  code=$(aws resourcegroupstaggingapi get-resources --region "$REGION" --resource-type-filters lambda:function \
    --tag-filters Key=sst:app,Values=chrisiveson "Key=sst:stage,Values=$1" --output json |
    jq -r --arg b "$base" '[.ResourceTagMappingList[].ResourceARN | capture($b + "(?<c>[A-Z][a-z]{5})Func") | .c] | unique | join(" ")')
  case "$code" in
    "") echo "$1: no subscriber found, allowing any. Re-run after the first deploy." >&2; echo "${base}*" ;;
    *" "*) echo "$1: more than one subscriber found: $code" >&2; return 1 ;;
    *) echo "${base}${code}*" ;;
  esac
}

create_environment() { # <environment> <tag pattern>
  gh api -X PUT "repos/${REPO}/environments/$1" --input - >/dev/null <<<'{
    "reviewers": [], "prevent_self_review": false,
    "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}'
  local policies="repos/${REPO}/environments/$1/deployment-branch-policies"
  if [ -z "$(gh api "$policies" --jq ".branch_policies[] | select(.type == \"tag\" and .name == \"$2\") | .id")" ]; then
    gh api -X POST "$policies" -f name="$2" -f type=tag >/dev/null
  fi
}

# SST shortens "chrisiveson-{stage}-" when a name is too long (chrisives-sit-, pro-), and drops it altogether for the
# revalidation subscriber. The sst:app / sst:stage tags separate the stages there. "IfExists" lets a create through.
boundary_policy() { # <stage> <name prefix for CloudFront functions> <DNS names, JSON>
  local stores policies subscriber
  subscriber=$(subscriber_name "$1")
  stores=$(aws cloudfront list-key-value-stores --output json | jq -c --arg s "$1" \
    '[.KeyValueStoreList.Items[]? | select(.Name | test("^chris.*-\($s)-ChrisIvesonSite")) | .ARN]')
  # Cache policy names hold no stage, so take this app's policies from the distribution serving the stage's domain.
  policies=$(aws cloudfront list-distributions --output json | jq -c --arg a "$account" --argjson dns "$3" \
    --argjson ours "$(aws cloudfront list-cache-policies --type custom --output json | jq -c \
      '[.CachePolicyList.Items[]?.CachePolicy | select(.CachePolicyConfig.Name | startswith("ChrisIvesonSite")) | .Id]')" \
    '[.DistributionList.Items[]? | select(.Aliases.Items // [] | index($dns[0])) | .. | .CachePolicyId? // empty]
      | unique | map(select(. as $id | $ours | index($id)) | "arn:aws:cloudfront::\($a):cache-policy/\(.)")')
  jq -nc --arg a "$account" --arg r "$REGION" --arg s "$1" --arg fn "$2" --argjson dns "$3" --arg zone "$HOSTED_ZONE_ID" \
    --arg subscriber "$subscriber" --argjson boot "$bootstrap" --argjson stores "$stores" --argjson policies "$policies" '
    {"aws:ResourceTag/sst:app": "chrisiveson", "aws:ResourceTag/sst:stage": $s} as $own
    | ["chris*-\($s)-ChrisIvesonSite*", $subscriber] as $names
    | {Version: "2012-10-17", Statement: ([
      {Action: "lambda:*", Resource: ($names | map("arn:aws:lambda:\($r):\($a):function:" + .)),
        Condition: {StringEqualsIfExists: $own}},
      {Action: ["lambda:CreateEventSourceMapping", "lambda:UpdateEventSourceMapping", "lambda:DeleteEventSourceMapping"],
        Resource: "*", Condition: {ArnLike: {"lambda:FunctionArn": ($names | map("arn:aws:lambda:\($r):\($a):function:" + .))}}},
      {Action: ["lambda:GetEventSourceMapping", "lambda:ListEventSourceMappings", "lambda:ListTags",
        "logs:DescribeLogGroups", "acm:DescribeCertificate", "acm:ListTagsForCertificate", "acm:RequestCertificate",
        "cloudfront:Get*", "cloudfront:List*", "cloudfront:Describe*", "cloudfront:CreateDistribution",
        "cloudfront:CreateCachePolicy", "cloudfront:CreateKeyValueStore", "route53:Get*", "route53:List*",
        "sts:GetCallerIdentity"], Resource: "*"},
      {Action: "lambda:TagResource", Resource: "arn:aws:lambda:\($r):\($a):event-source-mapping:*"},
      {Action: "logs:*", Resource: ($names | map("arn:aws:logs:\($r):\($a):log-group:/aws/lambda/" + .))},
      {Action: "dynamodb:*", Resource: "arn:aws:dynamodb:\($r):\($a):table/\($names[0])"},
      {Action: "sqs:*", Resource: "arn:aws:sqs:\($r):\($a):\($names[0])"},
      {Action: "s3:*", Resource: ["arn:aws:s3:::chris*-\($s)-chrisivesonsite*"]},
      {Action: ["s3:ListBucket", "s3:GetBucketLocation"],
        Resource: ["arn:aws:s3:::\($boot.state)", "arn:aws:s3:::\($boot.asset)"]},
      {Action: ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"], Resource: "arn:aws:s3:::\($boot.state)/*/chrisiveson/\($s)*"},
      {Action: ["s3:GetObject*", "s3:PutObject*", "s3:DeleteObject*"], Resource: ["arn:aws:s3:::\($boot.asset)/assets/ChrisIvesonSite*",
        "arn:aws:s3:::\($boot.asset)/sourcemap/chrisiveson/\($s)/*"]},
      {Action: "ssm:GetParameter", Resource: "arn:aws:ssm:\($r):\($a):parameter/sst/bootstrap"},
      {Action: ["ssm:GetParameter", "ssm:PutParameter"], Resource: "arn:aws:ssm:\($r):\($a):parameter/sst/passphrase/chrisiveson/\($s)"},
      {Action: ["secretsmanager:DescribeSecret", "secretsmanager:GetResourcePolicy", "secretsmanager:GetSecretValue"],
        Resource: "arn:aws:secretsmanager:\($r):\($a):secret:chrisiveson-site-secrets-\($s)-*"},
      {Action: ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey", "kms:DescribeKey", "kms:CreateGrant"], Resource: "*",
        Condition: {StringEquals: {"kms:ViaService": ((["lambda", "ssm", "secretsmanager"] | map("\(.).\($r).amazonaws.com")) + ["acm.us-east-1.amazonaws.com"])}}},
      {Action: ["cloudfront:UpdateDistribution", "cloudfront:DeleteDistribution", "cloudfront:CreateInvalidation",
        "cloudfront:UntagResource", "acm:DeleteCertificate"], Resource: "*", Condition: {StringEquals: $own}},
      {Action: ["cloudfront:TagResource", "acm:AddTagsToCertificate"], Resource: "*", Condition: {StringEqualsIfExists: $own}},
      {Action: "cloudfront:*", Resource: (["arn:aws:cloudfront::\($a):function/\($fn)-ChrisIvesonSite*"] + $stores + $policies)},
      (if $stores == [] then empty else {Action: "cloudfront-keyvaluestore:*", Resource: $stores} end),
      {Action: "route53:ChangeResourceRecordSets", Resource: "arn:aws:route53:::hostedzone/\($zone)",
        Condition: {"ForAllValues:StringLike": {"route53:ChangeResourceRecordSetsNormalizedRecordNames": $dns}}}
    ] | map({Effect: "Allow"} + .))}'
}

# Only roles that carry this stage's boundary can be created or given permissions, and the boundary cannot be removed.
iam_policy() { # <stage> <boundary ARN>
  local subscriber
  subscriber=$(subscriber_name "$1")
  jq -nc --arg a "$account" --arg s "$1" --arg boundary "$2" --arg subscriber "$subscriber" '
    {"aws:ResourceTag/sst:app": "chrisiveson", "aws:ResourceTag/sst:stage": $s} as $own
    | ["chris*-\($s)-ChrisIvesonSite*", $subscriber]
    | map("arn:aws:iam::\($a):role/" + .) as $roles
    | {Version: "2012-10-17", Statement: ([
      {Action: ["iam:Get*", "iam:List*"], Resource: $roles},
      {Action: ["iam:CreateRole", "iam:PutRolePermissionsBoundary", "iam:PutRolePolicy", "iam:DeleteRolePolicy",
        "iam:AttachRolePolicy", "iam:DetachRolePolicy"], Resource: $roles,
        Condition: {StringEquals: {"iam:PermissionsBoundary": $boundary}, StringEqualsIfExists: $own}},
      {Action: ["iam:DeleteRole", "iam:TagRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy"], Resource: $roles,
        Condition: {StringEqualsIfExists: $own}},
      {Action: "iam:PassRole", Resource: $roles, Condition: {StringEquals: {"iam:PassedToService": "lambda.amazonaws.com"}}}
    ] | map({Effect: "Allow"} + .))}'
}

setup_stage() { # <stage> <environment> <tag pattern> <CloudFront function prefix> <DNS names, JSON>
  local stage="$1" env="$2" role="chrisiveson-github-deploy-$1" name="chrisiveson-boundary-$1"
  local policy_arn="arn:aws:iam::${account}:policy/${name}" document trust old

  create_environment "$env" "$3" # before the role, so the role never trusts an unrestricted environment

  document=$(boundary_policy "$stage" "$4" "$5")
  if aws iam get-policy --policy-arn "$policy_arn" >/dev/null 2>&1; then
    # IAM keeps five versions at most.
    for old in $(aws iam list-policy-versions --policy-arn "$policy_arn" --query 'Versions[?!IsDefaultVersion].VersionId' --output text); do
      aws iam delete-policy-version --policy-arn "$policy_arn" --version-id "$old"
    done
    aws iam create-policy-version --policy-arn "$policy_arn" --policy-document "$document" --set-as-default >/dev/null
  else
    aws iam create-policy --policy-name "$name" --policy-document "$document" \
      --description "Most that chrisiveson.com ${stage} deploys and functions may do" >/dev/null
  fi

  trust=$(jq -nc --arg p "$provider_arn" --arg h "$PROVIDER_HOST" --arg sub "${sub_prefix}:environment:${env}" '{
    Version: "2012-10-17", Statement: [{Effect: "Allow", Principal: {Federated: $p}, Action: "sts:AssumeRoleWithWebIdentity",
      Condition: {StringEquals: {"\($h):aud": "sts.amazonaws.com", "\($h):sub": $sub}}}]}')
  if aws iam get-role --role-name "$role" >/dev/null 2>&1; then
    aws iam update-assume-role-policy --role-name "$role" --policy-document "$trust"
  else
    aws iam create-role --role-name "$role" --assume-role-policy-document "$trust" --max-session-duration 3600 \
      --description "GitHub Actions deploys of ${REPO} to ${stage}" >/dev/null
  fi
  aws iam attach-role-policy --role-name "$role" --policy-arn "$policy_arn"
  aws iam put-role-policy --role-name "$role" --policy-name iam --policy-document "$(iam_policy "$stage" "$policy_arn")"

  gh variable set AWS_DEPLOY_ROLE_ARN --repo "$REPO" --env "$env" --body "arn:aws:iam::${account}:role/${role}"
  echo "${stage}: environment ${env} (tags $3), role ${role}"
}

setup_stage sit sit 'sit-*' '*sit' '["sit.chrisiveson.com", "*.sit.chrisiveson.com"]'
setup_stage prod production 'release-*' '*pro*' \
  '["chrisiveson.com", "www.chrisiveson.com", "_*.chrisiveson.com"]'
