#!/usr/bin/env bash
# Reads or sets the Amazon Bedrock account data retention mode.
#
#   bedrock-retention.sh read
#     Terraform external data source protocol. Reads a JSON query on stdin:
#       {"regions": "us-east-1,us-west-2", "role_arn": "", "profile": "", "session_name": "x"}
#     Prints a JSON object of Region to mode on stdout.
#
#   bedrock-retention.sh set
#     Sets the mode in one Region, then reads it back to confirm. Takes its
#     input from the environment:
#       BEDROCK_RETENTION_REGION, BEDROCK_RETENTION_MODE (required)
#       BEDROCK_RETENTION_ROLE_ARN, BEDROCK_RETENTION_PROFILE,
#       BEDROCK_RETENTION_SESSION_NAME (optional)
#
# Requires the AWS CLI v2 and jq. Any AWS error, access denied included, stops
# the script with the AWS error text on stderr and a nonzero exit code.
set -euo pipefail

die() {
  printf 'bedrock-retention: %s\n' "$*" >&2
  exit 1
}

command -v aws >/dev/null 2>&1 || die "the aws CLI is not on PATH"
command -v jq >/dev/null 2>&1 || die "jq is not on PATH"

errfile=$(mktemp)
trap 'rm -f "$errfile"' EXIT

profile_name=""
role_arn=""
session_name="bedrock-zero-retention"

# aws_call REGION ARGS... : runs the CLI against one Region, prints stdout.
# On failure, stops with the CLI's own error text.
aws_call() {
  local region=$1
  shift
  local -a profile_args=()
  if [ -n "$profile_name" ]; then
    profile_args=(--profile "$profile_name")
  fi
  if ! AWS_REGION=$region AWS_DEFAULT_REGION=$region \
    aws ${profile_args[@]+"${profile_args[@]}"} --region "$region" --output json --no-cli-pager "$@" 2>"$errfile"; then
    die "region ${region}: aws $1 $2 failed: $(tr -s '\n' ' ' <"$errfile")"
  fi
}

# assume_role REGION : swaps the process credentials for the role's, when a role is set.
assume_role() {
  local region=$1
  [ -n "$role_arn" ] || return 0
  local creds
  creds=$(aws_call "$region" sts assume-role --role-arn "$role_arn" --role-session-name "$session_name") ||
    exit 1
  AWS_ACCESS_KEY_ID=$(jq -er '.Credentials.AccessKeyId' <<<"$creds") || die "assume-role ${role_arn}: no credentials in the response"
  AWS_SECRET_ACCESS_KEY=$(jq -er '.Credentials.SecretAccessKey' <<<"$creds") || die "assume-role ${role_arn}: no credentials in the response"
  AWS_SESSION_TOKEN=$(jq -er '.Credentials.SessionToken' <<<"$creds") || die "assume-role ${role_arn}: no credentials in the response"
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
  # The role's credentials replace any profile from here on.
  unset AWS_PROFILE
  profile_name=""
}

# get_mode REGION : prints the live mode.
get_mode() {
  local region=$1 body mode
  body=$(aws_call "$region" bedrock get-account-data-retention) || exit 1
  mode=$(jq -er '.mode' <<<"$body") || die "region ${region}: no mode in the response: ${body}"
  printf '%s' "$mode"
}

cmd_read() {
  local query regions_csv region mode result
  query=$(cat)
  regions_csv=$(jq -r '.regions // ""' <<<"$query")
  role_arn=$(jq -r '.role_arn // ""' <<<"$query")
  profile_name=$(jq -r '.profile // ""' <<<"$query")
  session_name=$(jq -r '.session_name // "bedrock-zero-retention"' <<<"$query")
  [ -n "$regions_csv" ] || die "the query has no regions"

  local -a regions=()
  IFS=',' read -r -a regions <<<"$regions_csv"

  assume_role "${regions[0]}"

  result='{}'
  for region in "${regions[@]}"; do
    mode=$(get_mode "$region") || exit 1
    result=$(jq -c --arg region "$region" --arg mode "$mode" '. + {($region): $mode}' <<<"$result")
  done
  printf '%s\n' "$result"
}

cmd_set() {
  local region=${BEDROCK_RETENTION_REGION:-}
  local target=${BEDROCK_RETENTION_MODE:-}
  local live
  [ -n "$region" ] || die "BEDROCK_RETENTION_REGION is not set"
  [ -n "$target" ] || die "BEDROCK_RETENTION_MODE is not set"
  role_arn=${BEDROCK_RETENTION_ROLE_ARN:-}
  profile_name=${BEDROCK_RETENTION_PROFILE:-}
  session_name=${BEDROCK_RETENTION_SESSION_NAME:-bedrock-zero-retention}

  assume_role "$region"
  aws_call "$region" bedrock put-account-data-retention --mode "$target" >/dev/null || exit 1
  live=$(get_mode "$region") || exit 1
  [ "$live" = "$target" ] || die "region ${region}: set ${target}, but the read-back returned ${live}"
  printf 'bedrock-retention: region %s: mode is %s\n' "$region" "$live" >&2
}

case "${1:-}" in
  read) cmd_read ;;
  set) cmd_set ;;
  *) die "usage: $0 read|set" ;;
esac
