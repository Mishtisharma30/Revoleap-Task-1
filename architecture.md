# Deployment architecture

Status: design only. Nothing here has been deployed or load-tested.

## Flow (two Availability Zones)

```mermaid
flowchart TB
    S[Student browser] -->|1. DNS query| R53[Route 53 alias record]
    R53 -.->|2. ALB addresses| S
    S -->|3. HTTPS 443 from 0.0.0.0/0| IGW[Internet Gateway]

    subgraph VPC["VPC 10.0.0.0/16"]
      subgraph PUB["Public subnets: route 0.0.0.0/0 to IGW"]
        ALB_A["ALB node, AZ-a<br/>10.0.0.0/24"]
        ALB_B["ALB node, AZ-b<br/>10.0.1.0/24"]
      end
      subgraph APP["Private app subnets: local + S3 gateway routes"]
        T_A["ECS Fargate tasks, AZ-a<br/>10.0.10.0/24"]
        T_B["ECS Fargate tasks, AZ-b<br/>10.0.11.0/24"]
      end
      subgraph DATA["Private DB subnets: local route only"]
        DB_A[("RDS PostgreSQL primary, AZ-a<br/>10.0.20.0/24")]
        DB_B[("RDS standby, AZ-b<br/>10.0.21.0/24")]
      end
      VPCE["Interface endpoints in both AZs<br/>ECR API, ECR DKR, Logs,<br/>Secrets Manager, X-Ray"]
    end
    S3GW["S3 gateway endpoint<br/>(ECR image layers)"]

    IGW -->|4. TCP 443| ALB_A
    IGW -->|4. TCP 443| ALB_B
    ALB_A -->|5. TCP 8080 from alb-sg| T_A
    ALB_A -->|5. TCP 8080| T_B
    ALB_B -->|5. TCP 8080| T_A
    ALB_B -->|5. TCP 8080 from alb-sg| T_B
    T_A -->|6. TCP 5432 TLS from app-sg| DB_A
    T_B -->|6. TCP 5432 TLS from app-sg| DB_A
    DB_A -->|synchronous replication| DB_B
    T_A -->|TCP 443| VPCE
    T_B -->|TCP 443| VPCE
    T_A -->|HTTPS| S3GW
    T_B -->|HTTPS| S3GW
```

An ACM certificate terminates TLS on the ALB. ALB-to-task traffic is HTTP inside the VPC.

## Routes

| Route table | Destination | Target |
|---|---|---|
| Public | 10.0.0.0/16 | local |
| Public | 0.0.0.0/0 | Internet Gateway |
| Private app | 10.0.0.0/16 | local |
| Private app | S3 prefix list | S3 gateway endpoint |
| Private DB | 10.0.0.0/16 | local |

## Security groups

| Group | Inbound | Outbound |
|---|---|---|
| alb-sg | TCP 443 from 0.0.0.0/0 | TCP 8080 to app-sg |
| app-sg | TCP 8080 from alb-sg | TCP 5432 to db-sg; TCP 443 to vpce-sg and the S3 prefix list |
| db-sg | TCP 5432 from app-sg | none needed |
| vpce-sg | TCP 443 from app-sg | none needed |

Tasks and the database have no public IP. No SSH port is open.

## Scaling

Assumption to verify: one task (1 vCPU, 2 GB) serves 40 requests/s with p95 below 800 ms.

| Period | Minimum tasks | Reason |
|---|---|---|
| Normal (20 req/s) | 2 (1 per AZ) | One surviving task covers 20 req/s |
| 08:40 to 09:45 on opening day | 12 (6 per AZ) | 200 req/s needs 5 tasks; 6 survivors give 240 req/s |

- Scheduled scaling raises the minimum before 09:00, because reactive scaling lags a sudden step.
- Target tracking covers surprises: CPU at 60% and ALB requests per target at 1500 per minute (25 req/s). Maximum is 20 tasks.
- Each task has a pool of 10 database connections. A rolling release at maximum scale can reach 40 tasks, or 400 connections. Set and verify `max_connections` above this.
- Database: start with `db.m6g.large` Multi-AZ and size it from the load test.

## Health checks

- `/health/ready` (ALB): the process can serve. It does not query the database, so a database failover does not cause ECS to replace every task.
- `/health/deep` (pipeline smoke test): also runs a read query.

## Single-AZ failure

- ALB stops routing to unhealthy targets; ECS starts replacements in the healthy AZ.
- If the primary database is lost, RDS fails over to the standby, typically in 60 to 120 seconds. Writes fail during this time. Clients retry with backoff; the unique constraint makes retries safe.
- At 200 req/s the 30-minute window has 360,000 requests, so the 1% error budget is 3,600, or 18 seconds of total failure. **A primary failover during the peak can break the 5xx target.** This design does not guarantee the target in that case.

## IAM

| Role | Permissions |
|---|---|
| ECS execution role | Pull from this ECR repository, write logs, read the one database secret |
| ECS task role | Send traces to X-Ray only |
| GitHub deploy role (one per environment) | Assumed through OIDC, limited to this repository and environment; push image, register task definitions, update one ECS service, `iam:PassRole` for the two roles above |

The database password lives in Secrets Manager. No static AWS keys are stored in GitHub. The application connects as a database user with only the table permissions it needs.

## Cost trade-off

**Scheduled peak capacity instead of running 12 tasks all day.** This pays for about 65 minutes of extra tasks, not 24 hours. The risk is that a wrong date or an earlier rush leaves only 2 tasks while scaling catches up, so the schedule is checked the day before.

The database stays Multi-AZ all the time: removing the standby would save money but fail the availability requirement.

## Assumption

The API calls no external internet service, so there is no NAT Gateway. If it needs one (email or external login), add a NAT Gateway in each AZ and a route from each private app subnet. Any sidecar images must be copied into private ECR.
