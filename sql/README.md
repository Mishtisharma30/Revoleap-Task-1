# Database notes

## Retry-safe submission

```mermaid
flowchart TD
    A[Student submits or retries] --> I["INSERT ... ON CONFLICT DO NOTHING"]
    I --> Q{Row returned?}
    Q -->|yes| N[201 Created]
    Q -->|no| S[SELECT the existing application]
    S --> K[200 OK with original result]
```

The unique constraint, not an application-side "check then insert", prevents duplicates. When two requests arrive together, one inserts; the other waits for it to commit, then inserts nothing. A retry never changes the status or submission time. A withdrawn application is returned as it is, not reopened.

## Index justification

`(job_id, submitted_at DESC, application_id DESC)` matches the filter and sort, so PostgreSQL can read 20 entries and stop instead of sorting every applicant for the job. `application_id` breaks timestamp ties. The unique index starts with `student_id`, so it cannot serve this query well. The cost is extra storage and work on each insert.

Verify on realistic data with `EXPLAIN (ANALYZE, BUFFERS) EXECUTE latest_for_job(7);`. On a tiny table the planner may choose another plan.

## Restore test (planned on RDS, not run)

```mermaid
flowchart LR
    M["Write marker row, note time T"] --> R[Point-in-time restore to T into a NEW instance]
    R --> C[Check schema, constraint, index, counts, marker]
    C --> A[Run API smoke test against the copy]
    A --> RT[Record restore time and data loss]
    RT --> D[Delete the temporary instance]
```

1. Enable automated backups (7 days retention) and take a snapshot before opening day.
2. Use a test database or synthetic data where possible. A restored production copy keeps production's access controls.
3. Restore into a new instance in the private DB subnets. Never overwrite production.
4. Pass when: rows committed before T are present, rows after T are absent, a duplicate insert adds nothing, and there are no duplicate `(student_id, job_id)` pairs.
5. Proposed targets: restore within 60 minutes, lose at most 5 minutes of data. Run monthly.

Multi-AZ is not a backup: a bad delete is copied to the standby.
