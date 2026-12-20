#!/usr/bin/env bash
# Configura el repositorio de forma reproducible (también sirve para el DRP).
# Uso: gh auth login && bash scripts/configurar-github.sh OWNER/REPO <usuario_de_A>
#  - crea develop
#  - rulesets de main y develop (sin excepciones)
#  - solo squash merge y borrado de ramas tras el merge
#  - entornos staging (solo develop) y production (solo main + aprobación de A)
#  - GITHUB_TOKEN de solo lectura por defecto
#  - secret scanning, push protection y Dependabot
set -euo pipefail
REPO="${1:?Uso: configurar-github.sh OWNER/REPO <usuario_de_A>}"
USER_A="${2:?Falta el usuario de A (aprobador de producción)}"
api() { gh api -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }
ok()  { echo "  ✔ $*"; }

# ID de GitHub Actions como app: los checks obligatorios solo cuentan si los publica Actions.
ACTIONS_APP_ID=15368

echo "==> Rama develop"
if api "repos/$REPO/branches/develop" >/dev/null 2>&1; then ok "develop ya existe"
else
  SHA=$(api "repos/$REPO/git/ref/heads/main" --jq .object.sha)
  api -X POST "repos/$REPO/git/refs" -f ref=refs/heads/develop -f sha="$SHA" >/dev/null && ok "develop creada desde main"
fi

echo "==> Ajustes de merge y seguridad"
api -X PATCH "repos/$REPO" --input - >/dev/null <<'JSON'
{
  "allow_squash_merge": true,
  "allow_merge_commit": false,
  "allow_rebase_merge": false,
  "allow_auto_merge": false,
  "allow_update_branch": true,
  "delete_branch_on_merge": true,
  "squash_merge_commit_title": "PR_TITLE",
  "squash_merge_commit_message": "PR_BODY",
  "has_wiki": false,
  "security_and_analysis": {
    "secret_scanning": { "status": "enabled" },
    "secret_scanning_push_protection": { "status": "enabled" }
  }
}
JSON
ok "solo squash, borrado de ramas, secret scanning y push protection"
api -X PUT "repos/$REPO/vulnerability-alerts" >/dev/null && ok "Dependabot alerts"
api -X PUT "repos/$REPO/automated-security-fixes" >/dev/null && ok "Dependabot security updates"
api -X PUT "repos/$REPO/actions/permissions/workflow" -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false >/dev/null \
  && ok "GITHUB_TOKEN de solo lectura por defecto"

echo "==> Rulesets"
ruleset() { # nombre rama
  cat <<JSON
{
  "name": "$1",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["refs/heads/$2"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "required_linear_history" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 1,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": true,
        "require_last_push_approval": true,
        "required_review_thread_resolution": true,
        "allowed_merge_methods": ["squash"]
    } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": true,
        "do_not_enforce_on_create": false,
        "required_status_checks": [
          { "context": "Test y build", "integration_id": $ACTIONS_APP_ID },
          { "context": "SAST y dependencias", "integration_id": $ACTIONS_APP_ID },
          { "context": "CodeQL", "integration_id": $ACTIONS_APP_ID }
        ]
    } }
  ]
}
JSON
}
for b in main develop; do
  NAME="Proteger $b"
  ID=$(api "repos/$REPO/rulesets" --jq ".[] | select(.name==\"$NAME\") | .id" || true)
  if [[ -n "$ID" ]]; then
    ruleset "$NAME" "$b" | api -X PUT "repos/$REPO/rulesets/$ID" --input - >/dev/null && ok "ruleset '$NAME' actualizado"
  else
    ruleset "$NAME" "$b" | api -X POST "repos/$REPO/rulesets" --input - >/dev/null && ok "ruleset '$NAME' creado"
  fi
done

echo "==> Entornos"
USER_A_ID=$(api "users/$USER_A" --jq .id 2>/dev/null || api "repos/$REPO/collaborators/$USER_A/permission" --jq .user.id)
env_branch() { # entorno rama
  api "repos/$REPO/environments/$1/deployment-branch-policies" --jq '.branch_policies[].name' 2>/dev/null | grep -qx "$2" \
    || api -X POST "repos/$REPO/environments/$1/deployment-branch-policies" -f name="$2" -f type=branch >/dev/null
}
api -X PUT "repos/$REPO/environments/staging" --input - >/dev/null <<'JSON'
{ "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true } }
JSON
env_branch staging develop && ok "staging: solo desde develop"
api -X PUT "repos/$REPO/environments/production" --input - >/dev/null <<JSON
{
  "wait_timer": 0,
  "prevent_self_review": true,
  "reviewers": [ { "type": "User", "id": $USER_A_ID } ],
  "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true }
}
JSON
env_branch production main && ok "production: solo desde main, aprobación de $USER_A y sin auto-aprobación"

echo
echo "Hecho. Revisa en Settings: Rules > Rulesets, General > Pull Requests, Environments y Code security."
