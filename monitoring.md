# Monitoring plan

Status: proposed alarms; none has been created or tested.

## The two targets

| Target | Metric (ALB, 1-minute periods) | Warning | Critical | First actions |
|---|---|---|---|---|
| p95 latency below 800 ms | `TargetResponseTime`, p95 | above 0.6 s in 3 of 5 minutes | above 0.8 s in 3 of 5 minutes | Check task CPU and count, then database CPU, connections and slow queries. Add tasks only if the tasks are the limit |
| Fewer than 1% 5xx | `100 * (target 5xx + ELB 5xx) / (RequestCount + ELB 5xx)` | above 0.5% in 2 of 3 minutes | at or above 1% in 2 of 3 minutes | Split ELB from target errors. Check healthy targets, recent release, RDS events. Roll back if it began with a release |

The ELB 5xx denominator is an approximation. Treat missing data as not breaching, and add an external HTTPS check every minute so that a total loss of traffic is noticed.

Also review both targets over the whole 09:00 to 09:30 window. At 200 req/s the error budget is 3,600 responses. ALB latency excludes the student's own network.

## Supporting signals

| Signal | Alert when | First action |
|---|---|---|
| Healthy targets per AZ | below 1 (below 5 during peak) for 2 minutes | Check ECS events and AZ health |
| ECS CPU | above 75% for 5 minutes | Scale out |
| ECS memory | above 80% for 5 minutes | Check for a leak; roll back if new |
| RDS CPU | above 80% for 5 minutes | Find the expensive query |
| RDS connections | above 70% of the limit | Check pools and task count |
| RDS free storage | below 20% | Increase storage |
| RDS failover event | any | Confirm recovery and retry success |

## Alarm flow

```mermaid
flowchart LR
    M[ALB, ECS and RDS metrics] --> CW[CloudWatch alarms]
    CW --> SNS[SNS topic]
    SNS --> O[On-call person]
    O --> D[Dashboard]
    D --> L[Logs and traces]
    L --> X[Scale, fix or roll back]
```

## Following one request

```mermaid
flowchart LR
    S[Student] --> ALB["ALB adds X-Amzn-Trace-Id"]
    ALB --> API[API logs the trace ID]
    API --> DB["Database span: operation and duration only"]
    ALB --> S3[(ALB access logs in S3)]
    API --> CWL[(CloudWatch Logs)]
    API --> XR[OpenTelemetry sidecar to X-Ray]
```

The API keeps the trace ID from the ALB, returns it in an `X-Request-Id` response header, and writes it in every log line:

```json
{"time":"2026-01-15T09:04:12Z","trace_id":"Root=1-example","route":"POST /applications","status":201,"duration_ms":143,"db_ms":38,"image":"sha256:example","az":"a"}
```

To follow a request: take the ID from the user's error screen, then run this in Logs Insights and search the same ID in X-Ray and the ALB logs.

```
fields @timestamp, route, status, duration_ms, db_ms
| filter trace_id like "1-example"
| sort @timestamp asc
```

## Protecting student data

- Log only an approved list of fields. Never log names, emails, student IDs, request bodies, cookies, tokens or résumés.
- Do not put student identifiers in URLs, because ALB logs record URLs.
- Record no SQL parameter values in traces. On RDS set `log_parameter_max_length=0` and `log_parameter_max_length_on_error=0`, and check error messages for values.
- ALB logs contain client IP addresses: encrypt, restrict access and delete after 30 days. Keep application logs for 30 days.
