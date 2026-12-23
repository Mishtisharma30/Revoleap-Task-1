# Task 1: Placement portal on AWS

A design for a college placement portal whose API must handle a jump from 20 to 200 requests per second for 30 minutes when applications open at 09:00.

> **Status:** design exercise. Nothing is deployed to AWS and there is no application code. Only the SQL was run on a local machine.

## Contents

1. [Requirements](#requirements)
2. [Architecture](#architecture)
3. [CI/CD pipeline](#cicd-pipeline)
4. [Database](#database)
5. [Local run](#local-run)
6. [Monitoring](#monitoring)
7. [Testing plan and weakest point](#testing-plan-and-weakest-point)
8. [Glossary](#glossary)

## Requirements

| Requirement | Design response |
|---|---|
| 200 requests/s for 30 minutes | Scheduled scaling to 12 tasks before 09:00 |
| Survive one Availability Zone failure | ALB, tasks and database across two zones |
| One application per student per job | Unique constraint on `(student_id, job_id)` |
| Safe retries | `ON CONFLICT DO NOTHING` |
| Daily releases | One image digest, staging then production, with rollback |
| p95 below 800 ms, 5xx below 1% | CloudWatch alarms with first actions |

## Architecture

![Deployment architecture](images/architecture.png)

- **Flow:** Route 53 resolves the name; HTTPS goes to the Application Load Balancer, then ECS Fargate tasks, then RDS PostgreSQL.
- **Network:** only the load balancer is public. Tasks and database are in private subnets.
- **Ports:** 443 from the internet, 8080 from the load balancer to tasks, 5432 from tasks to the database.
- **Scaling:** at least 2 tasks normally and 12 during the peak, assuming 40 requests/s per task (not yet measured).
- **Cost trade-off:** peak capacity is scheduled instead of running all day. A wrong schedule leaves reactive scaling to catch up.

Routes, security groups and IAM roles: [architecture.md](architecture.md)

## CI/CD pipeline

### Successful release

![Release path](images/release.png)

### Failed health check and rollback

![Rollback path](images/rollback.png)

The test and migration steps are pseudocode, and the workflow has never run in GitHub Actions. The rollback script was checked only with a stand-in `aws` command.

Files: [deploy.yml](pipeline/deploy.yml), [deploy.sh](pipeline/deploy.sh), [notes](pipeline/README.md)

## Database

![Retry-safe submission](images/retry.png)

The index `(job_id, submitted_at DESC, application_id DESC)` matches the filter and order of the latest-20 query, so PostgreSQL does not need to sort every applicant for a job.

### Restore test (planned, not run on RDS)

![Restore test](images/restore.png)

Files: [schema.sql](sql/schema.sql), [notes](sql/README.md)

## Local run

`sql/schema.sql` was run on PostgreSQL 16 on Windows:

![Local SQL output](images/sql-local-run.png)

| Output | Meaning |
|---|---|
| `INSERT 0 1` | First submission stored |
| `INSERT 0 0` | Retry stored nothing |
| Final row | Latest applications for job 7 |

To repeat it, run in PowerShell from this folder (enter your own `postgres` password when asked):

```powershell
$bin = "C:\Program Files\PostgreSQL\16\bin"
& "$bin\createdb.exe" -U postgres portal
& "$bin\psql.exe" -U postgres -d portal -v ON_ERROR_STOP=1 -f sql/schema.sql
```

## Monitoring

| Target | Critical alarm | First action |
|---|---|---|
| p95 latency | above 0.8 s in 3 of 5 minutes | Check task and database load |
| 5xx rate | at or above 1% in 2 of 3 minutes | Separate load balancer and task errors; roll back if a release caused it |

![Alarm flow](images/alarms.png)

### Following one request

![Request tracing](images/tracing.png)

Logs carry a trace ID and never names, student IDs or request bodies. Details: [monitoring.md](monitoring.md)

## Testing plan and weakest point

**Weakest point:** database failover typically takes 60 to 120 seconds. At 200 requests/s, the 1% error budget for 30 minutes (3,600 requests) equals only 18 seconds of total failure, so a failover at peak can break the target.

![Load and failure test](images/load-test.png)

## Glossary

| Term | Meaning |
|---|---|
| AZ | Availability Zone, an isolated location within an AWS region |
| ALB | Application Load Balancer |
| ECS Fargate | Runs containers without managing servers |
| RDS Multi-AZ | Managed database with a standby in a second zone |
| OIDC | Short-lived login from GitHub to AWS, with no stored keys |
| p95 | 95% of requests are at least this fast |
| Image digest | Fixed fingerprint of one container image |
