# CI/CD architecture

## Successful release path

```mermaid
flowchart LR
    C[Commit to main] --> T[Tests]
    T -->|pass| B[Build image once]
    B --> E[(ECR: image digest)]
    E --> MS[Staging migration]
    MS --> DS[Deploy to staging]
    DS --> HS{Stable and healthy?}
    HS -->|yes| AP[Manual approval]
    AP --> MP[Production migration]
    MP --> DP[Deploy same digest]
    DP --> HP{Stable and healthy?}
    HP -->|yes| OK[Release complete]
```

## Failed health check and rollback path

```mermaid
flowchart LR
    REC[Record current task definition] --> D[Deploy new task definition]
    D --> H{"ECS stable, new revision active,<br/>/health/deep passes?"}
    H -->|no| RB[Redeploy recorded task definition]
    RB --> V{Healthy again?}
    V -->|yes| F[Mark pipeline failed, keep old image]
    V -->|no| P[Page on-call]
    T[Test or staging failure] --> STOP[Stop: production unchanged]
```

## Required ECS service settings

- Rolling deployment, `minimumHealthyPercent=100`, `maximumPercent=200`.
- Deployment circuit breaker with rollback enabled, as a second safety net.
- The container in the task definition is named `api`.

## What is real and what is not

| Part | State |
|---|---|
| `deploy.sh` success and rollback logic | Run locally with a stand-in `aws` command only |
| `deploy.yml` | YAML parsed only; never run in GitHub Actions |
| Tests and database migration steps | Pseudocode. The test step fails on purpose until replaced |
| Docker build | Needs the application's Dockerfile |
| AWS roles, ECR, ECS, environment variables | Must be created first; untested |

Migrations only add things (expand first, remove later), so the old image still works after a rollback. Rollback does not undo schema changes.

The script needs an existing, healthy service. The first ever deployment is a manual bootstrap.
