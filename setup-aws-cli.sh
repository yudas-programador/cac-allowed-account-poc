#!/usr/bin/env bash
# Alternative to the CloudFormation template: create the GitHub OIDC provider
# and the assumable role with plain AWS CLI. Run on Kali with `aws` configured
# for YOUR OWN throwaway AWS account.
#
# Usage:
#   ./setup-aws-cli.sh <github_org> <repo_name>
# Example:
#   ./setup-aws-cli.sh yud4s cac-allowed-account-poc
set -euo pipefail

ORG="${1:?usage: setup-aws-cli.sh <github_org> <repo_name>}"
REPO="${2:?usage: setup-aws-cli.sh <github_org> <repo_name>}"
ROLE_NAME="gh-oidc-poc"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
echo "[*] Your AWS account id (REAL_ACCOUNT_ID): ${ACCOUNT_ID}"

# 1) Create the GitHub OIDC provider (idempotent: ignore if it already exists)
PROVIDER_ARN="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"
if ! aws iam get-open-id-connect-provider --open-id-connect-provider-arn "${PROVIDER_ARN}" >/dev/null 2>&1; then
  echo "[*] Creating GitHub OIDC provider..."
  aws iam create-open-id-connect-provider \
    --url "https://token.actions.githubusercontent.com" \
    --client-id-list "sts.amazonaws.com" \
    --thumbprint-list "6938fd4d98bab03faadb97b34396831e3780aea1" >/dev/null
else
  echo "[*] OIDC provider already exists, reusing it."
fi

# 2) Trust policy: only this repo can assume the role, only with aud=sts.amazonaws.com
TRUST="$(cat <<JSON
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "Federated": "${PROVIDER_ARN}" },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
      "StringLike":   { "token.actions.githubusercontent.com:sub": "repo:${ORG}/${REPO}:*" }
    }
  }]
}
JSON
)"

# 3) Create the role (no permission policies attached -> harmless)
if aws iam get-role --role-name "${ROLE_NAME}" >/dev/null 2>&1; then
  echo "[*] Role exists; updating trust policy."
  aws iam update-assume-role-policy --role-name "${ROLE_NAME}" --policy-document "${TRUST}"
else
  echo "[*] Creating role ${ROLE_NAME}..."
  aws iam create-role --role-name "${ROLE_NAME}" --assume-role-policy-document "${TRUST}" \
    --max-session-duration 3600 >/dev/null
fi

ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"
echo ""
echo "=========================================================="
echo " Set these repo Variables (Settings > Secrets and variables > Actions > Variables):"
echo "   AWS_ROLE_ARN      = ${ROLE_ARN}"
echo "   REAL_ACCOUNT_ID   = ${ACCOUNT_ID}"
echo "   WRONG_ACCOUNT_ID  = 999999999999"
echo "=========================================================="
echo ""
echo "[cleanup later]"
echo "  aws iam delete-role --role-name ${ROLE_NAME}"
echo "  aws iam delete-open-id-connect-provider --open-id-connect-provider-arn ${PROVIDER_ARN}"
