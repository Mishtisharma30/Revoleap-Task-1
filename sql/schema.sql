-- PostgreSQL 16. Run on an empty database: psql -v ON_ERROR_STOP=1 -f schema.sql

CREATE TABLE applications (
    application_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id     bigint      NOT NULL,
    job_id         bigint      NOT NULL,
    status         text        NOT NULL DEFAULT 'submitted'
                   CHECK (status IN ('submitted', 'shortlisted', 'rejected', 'withdrawn')),
    submitted_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT one_application_per_job UNIQUE (student_id, job_id)
);

-- Serves "latest 20 for one job": equality on job_id, then rows already in order.
CREATE INDEX applications_job_latest
    ON applications (job_id, submitted_at DESC, application_id DESC);

-- Retry-safe insert. $1 = student_id (from the login session, never the request body), $2 = job_id.
PREPARE submit_application (bigint, bigint) AS
    INSERT INTO applications (student_id, job_id)
    VALUES ($1, $2)
    ON CONFLICT (student_id, job_id) DO NOTHING
    RETURNING application_id, status, submitted_at;

-- If the insert returns no row, run this as a SEPARATE statement (READ COMMITTED)
-- and return the original application as a success.
PREPARE get_application (bigint, bigint) AS
    SELECT application_id, status, submitted_at
    FROM applications
    WHERE student_id = $1 AND job_id = $2;

PREPARE latest_for_job (bigint) AS
    SELECT application_id, student_id, status, submitted_at
    FROM applications
    WHERE job_id = $1
    ORDER BY submitted_at DESC, application_id DESC
    LIMIT 20;

-- Example with made-up IDs
EXECUTE submit_application(1001, 7);   -- inserts one row
EXECUTE submit_application(1001, 7);   -- retry: inserts nothing
EXECUTE get_application(1001, 7);      -- returns the original
EXECUTE latest_for_job(7);
