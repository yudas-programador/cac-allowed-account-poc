# Live PoC — `configure-aws-credentials` `allowed-account-ids` OIDC bypass

Goal: a **real GitHub Actions run** proving that, on the OIDC flow,
`aws-actions/configure-aws-credentials@v6.2.0` assumes a role / exports
credentials for an account that is **not** in `allowed-account-ids` and the
action **succeeds** (the docs say it must fail).

You only need **one** throwaway AWS account. The trick: set
`allowed-account-ids` to any 12-digit account id that is **not yours**
(e.g. `999999999999`). The role lives in your real account, so if the guardrail
worked the action would fail — it doesn't.

Everything here uses **your own** AWS account and **your own** GitHub repo. No
AWS customer resources are touched. The PoC role has **zero** permission
policies attached (it can only be assumed and call `sts:GetCallerIdentity`).

---

## Steps (~15 min if you already have an AWS account)

### 1. Create the PoC GitHub repo (public = shareable run URL)
```bash
# on Kali
gh repo create cac-allowed-account-poc --public --clone
cd cac-allowed-account-poc
mkdir -p .github/workflows
cp /path/to/configure-aws-credentials-live-poc/.github/workflows/poc.yml .github/workflows/
git add . && git commit -m "live PoC: allowed-account-ids OIDC bypass" && git push
```

### 2. Create the AWS OIDC provider + role (throwaway account)
Pick ONE:

**CloudFormation (one shot):**
```bash
aws cloudformation deploy \
  --template-file cloudformation/oidc-role.yaml \
  --stack-name cac-poc \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides GitHubOrg=<your_gh_user> RepoName=cac-allowed-account-poc

aws cloudformation describe-stacks --stack-name cac-poc \
  --query "Stacks[0].Outputs" --output table
# -> note RoleArn and AccountId
```

**or AWS CLI script:**
```bash
./setup-aws-cli.sh <your_gh_user> cac-allowed-account-poc
```

### 3. Set the repo variables
Repo → Settings → Secrets and variables → Actions → **Variables** tab:

| Name              | Value                                                   |
|-------------------|---------------------------------------------------------|
| `AWS_ROLE_ARN`    | `arn:aws:iam::<YOUR_ACCOUNT_ID>:role/gh-oidc-poc`       |
| `REAL_ACCOUNT_ID` | `<YOUR_ACCOUNT_ID>` (12 digits, the one that owns role) |
| `WRONG_ACCOUNT_ID`| `999999999999` (any 12-digit id you do NOT own)         |

(Optional contrast job 3: also set variable `RUN_IAM_CONTRAST=true` and secrets
`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` of a throwaway IAM user.)

### 4. Run it
Repo → Actions → **poc-allowed-account-ids-oidc-bypass** → Run workflow
(or it runs on push to `main`).

### 5. Expected result (= the bug)
- **Job `oidc-wrong-allowlist` is GREEN** even though `allowed-account-ids` was
  `999999999999` and the role is in `<YOUR_ACCOUNT_ID>`.
  - "Configure AWS creds…" step logs `Authenticated as assumedRoleId …` and does
    **not** fail.
  - "Show that the guardrail was bypassed" prints the real account ≠ allow-list.
  - `aws sts get-caller-identity` confirms the credentials are live.
- **Job `oidc-correct-allowlist` is GREEN** too → the allow-list value has no
  effect on OIDC either way.
- (Optional) **Job `iam-keys-wrong-allowlist`** shows the configure step
  **failing** with the same wrong allow-list → proves the guardrail works for
  static keys but not OIDC.

If AWS had fixed it, job 1 would be **RED** with
`The account ID of the provided credentials (<real>) does not match any of the
expected account IDs: 999999999999`.

---

## What to attach to the HackerOne report
1. **Public run URL** of the workflow (best — the analyst can open the live logs).
2. Screenshot of the Actions summary: job 1 + job 2 green, job 3 (if run) showing
   the expected failure inside.
3. Screenshot/log excerpt of the **"Configure AWS creds via OIDC with a WRONG
   allowed-account-ids"** step: it succeeded (`Authenticated as assumedRoleId …`).
4. Screenshot/log excerpt of the **"Show that the guardrail was bypassed"** step:
   `allowed-account-ids = 999999999999`, resolved account = `<your real id>`.
5. The `poc.yml` workflow file (pinned to commit
   `e7f100cf4c008499ea8adda475de1042d6975c7b` = v6.2.0).

Redact your real 12-digit account id if you prefer (mask all but last 4); the
bug does not depend on the specific value, only on real ≠ allow-list.

## Cleanup
```bash
aws cloudformation delete-stack --stack-name cac-poc
# or, if you used the CLI script:
aws iam delete-role --role-name gh-oidc-poc
aws iam delete-open-id-connect-provider \
  --open-id-connect-provider-arn arn:aws:iam::<YOUR_ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com
gh repo delete cac-allowed-account-poc --yes   # optional
```
