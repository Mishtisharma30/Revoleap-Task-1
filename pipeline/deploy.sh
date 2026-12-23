#!/usr/bin/env bash
# Deploy an image to an ECS service; return to the previous task definition on failure.
# Usage: deploy.sh CLUSTER SERVICE IMAGE_DIGEST BASE_URL
# Tested only with a stand-in `aws` command, never against AWS.
set -euo pipefail
CLUSTER=$1 SERVICE=$2 IMAGE=$3 BASE_URL=$4

current_task_def() {
  aws ecs describe-services --cluster "$CLUSTER" --services "$SERVICE" \
    --query 'services[0].taskDefinition' --output text
}

# Each step returns non-zero on failure; do not rely on set -e inside this function.
release() {
  aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" \
    --task-definition "$1" >/dev/null || return 1
  aws ecs wait services-stable --cluster "$CLUSTER" --services "$SERVICE" || return 1
  # The ECS circuit breaker may have rolled back and still look "stable".
  [ "$(current_task_def)" = "$1" ] || return 1
  curl --fail --silent --show-error --max-time 5 --retry 5 --retry-delay 5 \
    --retry-all-errors "$BASE_URL/health/deep" >/dev/null
}

PREVIOUS=$(current_task_def)   # known good: pinned to an image digest
echo "Known good task definition: $PREVIOUS"

NEW_JSON=$(aws ecs describe-task-definition --task-definition "$PREVIOUS" \
  --query taskDefinition --output json |
  jq --arg img "$IMAGE" '
    (.containerDefinitions[] | select(.name=="api") | .image) = $img
    | del(.taskDefinitionArn, .revision, .status, .requiresAttributes,
          .compatibilities, .registeredAt, .registeredBy)')
NEW=$(aws ecs register-task-definition --cli-input-json "$NEW_JSON" \
  --query 'taskDefinition.taskDefinitionArn' --output text)

if release "$NEW"; then
  echo "Release succeeded: $NEW"
  exit 0
fi

echo "Health check or rollout failed. Rolling back to $PREVIOUS" >&2
if release "$PREVIOUS"; then
  echo "Rollback succeeded. The release is still marked failed." >&2
else
  echo "ROLLBACK FAILED. Page the on-call person." >&2
fi
exit 1
