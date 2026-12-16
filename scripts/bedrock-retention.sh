#!/usr/bin/env bash
# Reads or sets the Amazon Bedrock account data retention mode.
#
# Bedrock keeps a separate account-level setting per Region for each of two
# endpoints:
#   bedrock-runtime  AWS CLI: aws bedrock get/put-account-data-retention
#   bedrock-mantle   HTTP GET/PUT https://bedrock-mantle.<region>.api.aws/v1/data_retention,
#                    signed with SigV4 for the service name bedrock-mantle.
#                    There is no AWS CLI command for it, so curl signs the call.
#
#   bedrock-retention.sh read
#     Terraform external data source protocol. Reads a JSON query on stdin:
#       {"regions": "us-east-1,us-west-2",
#        "endpoints": "bedrock-runtime,bedrock-mantle",
#        "check_openai_zdr": "true",
#        "role_arn": "", "profile": "", "session_name": "x"}
#     Prints a flat JSON object of strings on stdout:
#       modes              JSON object of "<region>/<endpoint>" to mode
#       openai_zdr_status  status of the openai-zdr trusted access program,
#                          read once in the first Region; "unavailable" when
#                          the read fails; "not_checked" when check_openai_zdr
#                          is not "true"
#       openai_zdr_error   the error text when the status is "unavailable"
#
#   bedrock-retention.sh set
#     Sets the mode for one Region and endpoint, then reads it back to confirm.
#     Takes its input from the environment:
#       BEDROCK_RETENTION_REGION, BEDROCK_RETENTION_MODE (required)
#       BEDROCK_RETENTION_ENDPOINT (bedrock-runtime or bedrock-mantle;
#         default bedrock-runtime)
#       BEDROCK_RETENTION_ROLE_ARN, BEDROCK_RETENTION_PROFILE,
#       BEDROCK_RETENTION_SESSION_NAME (optional)
#
# Requires the AWS CLI v2, jq, and curl 7.75 or later (for --aws-sigv4). Any
# AWS error, access denied included, stops the script with the AWS error text
# on stderr and a nonzero exit code. The openai-zdr status read is the one
# exception: its failure is recorded, not fatal.
set -euo pipefail

die() {
  printf 'bedrock-retention: %s\n' "$*" >&2
  exit 1
}

command -v aws >/dev/null 2>&1 || die "the aws CLI is not on PATH"
command -v jq >/dev/null 2>&1 || die "jq is not on PATH"

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
errfile="$workdir/stderr"
bodyfile="$workdir/body"

profile_name=""
role_arn=""
session_name="bedrock-zero-retention"

# Credentials for the curl calls to bedrock-mantle. Loaded once, on first use.
sigv4_loaded=""
sigv4_key_id=""
sigv4_secret=""
sigv4_token=""

# aws_try REGION ARGS... : runs the CLI against one Region, prints stdout.
# Returns the CLI's exit code; the CLI's stderr is left in $errfile.
aws_try() {
  local region=$1
  shift
  local -a profile_args=()
  if [ -n "$profile_name" ]; then
    profile_args=(--profile "$profile_name")
  fi
  AWS_REGION=$region AWS_DEFAULT_REGION=$region \
    aws ${profile_args[@]+"${profile_args[@]}"} --region "$region" --output json --no-cli-pager "$@" 2>"$errfile"
}

# aws_call REGION ARGS... : like aws_try, but stops with the CLI's own error text.
aws_call() {
  local region=$1
  if ! aws_try "$@"; then
    die "region ${region}: aws $2 $3 failed: $(tr -s '\n' ' ' <"$errfile")"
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

# load_sigv4_credentials REGION : fills the sigv4_* variables for curl.
# After assume_role the role's keys are in the environment. Without a role,
# the CLI resolves the credential chain, the profile included.
load_sigv4_credentials() {
  local region=$1 creds
  [ -z "$sigv4_loaded" ] || return 0
  if [ -n "$role_arn" ]; then
    sigv4_key_id=${AWS_ACCESS_KEY_ID:-}
    sigv4_secret=${AWS_SECRET_ACCESS_KEY:-}
    sigv4_token=${AWS_SESSION_TOKEN:-}
  else
    creds=$(aws_call "$region" configure export-credentials --format process) || exit 1
    sigv4_key_id=$(jq -er '.AccessKeyId' <<<"$creds") || die "export-credentials: no AccessKeyId in the output"
    sigv4_secret=$(jq -er '.SecretAccessKey' <<<"$creds") || die "export-credentials: no SecretAccessKey in the output"
    sigv4_token=$(jq -r '.SessionToken // ""' <<<"$creds")
  fi
  [ -n "$sigv4_key_id" ] && [ -n "$sigv4_secret" ] || die "no credentials for the bedrock-mantle call"
  sigv4_loaded=1
}

# mantle_call REGION METHOD [BODY] : calls /v1/data_retention on the
# bedrock-mantle endpoint of REGION and prints the response body. Stops with
# the HTTP status and response body on any non-2xx answer.
mantle_call() {
  local region=$1 method=$2 body=${3:-} url http_code
  command -v curl >/dev/null 2>&1 || die "curl is not on PATH"
  load_sigv4_credentials "$region"
  url="https://bedrock-mantle.${region}.api.aws/v1/data_retention"

  local -a body_args=()
  if [ -n "$body" ]; then
    body_args=(-H "Content-Type: application/json" --data-binary "$body")
  fi

  # The credentials go to curl as a config file on stdin, so they never
  # appear in the process list.
  : >"$bodyfile"
  if ! http_code=$(
    {
      printf 'user = "%s:%s"\n' "$sigv4_key_id" "$sigv4_secret"
      if [ -n "$sigv4_token" ]; then
        printf 'header = "x-amz-security-token: %s"\n' "$sigv4_token"
      fi
    } | curl --config - --silent --show-error \
      --aws-sigv4 "aws:amz:${region}:bedrock-mantle" \
      -X "$method" ${body_args[@]+"${body_args[@]}"} \
      --output "$bodyfile" --write-out '%{http_code}' \
      "$url" 2>"$errfile"
  ); then
    die "region ${region}: bedrock-mantle ${method} ${url} failed: $(tr -s '\n' ' ' <"$errfile") $(tr -s '\n' ' ' <"$bodyfile")"
  fi
  case "$http_code" in
    2??) cat "$bodyfile" ;;
    *) die "region ${region}: bedrock-mantle ${method} ${url} returned HTTP ${http_code}: $(tr -s '\n' ' ' <"$bodyfile")" ;;
  esac
}

# get_mode REGION ENDPOINT : prints the live mode.
get_mode() {
  local region=$1 endpoint=$2 body mode
  case "$endpoint" in
    bedrock-runtime) body=$(aws_call "$region" bedrock get-account-data-retention) || exit 1 ;;
    bedrock-mantle) body=$(mantle_call "$region" GET) || exit 1 ;;
    *) die "unknown endpoint ${endpoint}" ;;
  esac
  mode=$(jq -er '.mode' <<<"$body") || die "region ${region}: ${endpoint}: no mode in the response: ${body}"
  printf '%s' "$mode"
}

# put_mode REGION ENDPOINT MODE
put_mode() {
  local region=$1 endpoint=$2 target=$3
  case "$endpoint" in
    bedrock-runtime) aws_call "$region" bedrock put-account-data-retention --mode "$target" >/dev/null || exit 1 ;;
    bedrock-mantle) mantle_call "$region" PUT "$(jq -cn --arg mode "$target" '{mode: $mode}')" >/dev/null || exit 1 ;;
    *) die "unknown endpoint ${endpoint}" ;;
  esac
}

cmd_read() {
  local query regions_csv endpoints_csv check_zdr region endpoint mode modes body
  local zdr_status="not_checked" zdr_error=""
  query=$(cat)
  regions_csv=$(jq -r '.regions // ""' <<<"$query")
  endpoints_csv=$(jq -r '.endpoints // "bedrock-runtime,bedrock-mantle"' <<<"$query")
  check_zdr=$(jq -r '.check_openai_zdr // "true"' <<<"$query")
  role_arn=$(jq -r '.role_arn // ""' <<<"$query")
  profile_name=$(jq -r '.profile // ""' <<<"$query")
  session_name=$(jq -r '.session_name // "bedrock-zero-retention"' <<<"$query")
  [ -n "$regions_csv" ] || die "the query has no regions"
  [ -n "$endpoints_csv" ] || die "the query has no endpoints"

  local -a regions=() endpoints=()
  IFS=',' read -r -a regions <<<"$regions_csv"
  IFS=',' read -r -a endpoints <<<"$endpoints_csv"

  assume_role "${regions[0]}"
  # Loaded here, in this shell, so the command substitutions below reuse them.
  case ",${endpoints_csv}," in
    *,bedrock-mantle,*) load_sigv4_credentials "${regions[0]}" ;;
  esac

  modes='{}'
  for region in "${regions[@]}"; do
    for endpoint in "${endpoints[@]}"; do
      mode=$(get_mode "$region" "$endpoint") || exit 1
      modes=$(jq -c --arg key "${region}/${endpoint}" --arg mode "$mode" '. + {($key): $mode}' <<<"$modes")
    done
  done

  # Enrollment in openai-zdr is account-wide, so one read is enough. The
  # program is not offered everywhere (GovCloud answers with an error), so a
  # failure is recorded as "unavailable" rather than failing the plan.
  if [ "$check_zdr" = "true" ]; then
    if body=$(aws_try "${regions[0]}" bedrock get-trusted-access-program --program-identifier openai-zdr) &&
      zdr_status=$(jq -er '.status' <<<"$body" 2>/dev/null); then
      :
    else
      zdr_status="unavailable"
      if [ -s "$errfile" ]; then
        zdr_error=$(tr -s '\n' ' ' <"$errfile")
      else
        zdr_error="no status in the response: ${body:-}"
      fi
    fi
  fi

  jq -cn --arg modes "$modes" --arg status "$zdr_status" --arg error "$zdr_error" \
    '{modes: $modes, openai_zdr_status: $status, openai_zdr_error: $error}'
}

cmd_set() {
  local region=${BEDROCK_RETENTION_REGION:-}
  local target=${BEDROCK_RETENTION_MODE:-}
  local endpoint=${BEDROCK_RETENTION_ENDPOINT:-bedrock-runtime}
  local live
  [ -n "$region" ] || die "BEDROCK_RETENTION_REGION is not set"
  [ -n "$target" ] || die "BEDROCK_RETENTION_MODE is not set"
  case "$endpoint" in
    bedrock-runtime | bedrock-mantle) ;;
    *) die "BEDROCK_RETENTION_ENDPOINT must be bedrock-runtime or bedrock-mantle, not ${endpoint}" ;;
  esac
  role_arn=${BEDROCK_RETENTION_ROLE_ARN:-}
  profile_name=${BEDROCK_RETENTION_PROFILE:-}
  session_name=${BEDROCK_RETENTION_SESSION_NAME:-bedrock-zero-retention}

  assume_role "$region"
  if [ "$endpoint" = "bedrock-mantle" ]; then
    load_sigv4_credentials "$region"
  fi
  put_mode "$region" "$endpoint" "$target"
  live=$(get_mode "$region" "$endpoint") || exit 1
  [ "$live" = "$target" ] || die "region ${region}: ${endpoint}: set ${target}, but the read-back returned ${live}"
  printf 'bedrock-retention: region %s: %s: mode is %s\n' "$region" "$endpoint" "$live" >&2
}

case "${1:-}" in
  read) cmd_read ;;
  set) cmd_set ;;
  *) die "usage: $0 read|set" ;;
esac
