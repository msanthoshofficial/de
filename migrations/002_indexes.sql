-- ============================================================
-- Migration 002: Indexing Strategy
-- GIN indexes for JSONB dynamic filtering
-- B-Tree indexes for single-column bitmap scans
-- ============================================================

BEGIN;

-- ============================================================
-- GIN INDEXES — JSONB DYNAMIC FILTERING
-- Uses jsonb_path_ops for ~30% smaller indexes and faster @> queries
-- ============================================================

-- Canonical computer attributes: primary target for all dynamic filters
CREATE INDEX IF NOT EXISTS idx_cca_attrs_gin
    ON canonical_computer_attributes USING GIN (attributes jsonb_path_ops);

-- Domain payload overflow columns (variable/vendor-specific data)
CREATE INDEX IF NOT EXISTS idx_av_payload_gin
    ON domain_av USING GIN (payload jsonb_path_ops);

CREATE INDEX IF NOT EXISTS idx_patch_payload_gin
    ON domain_patch USING GIN (payload jsonb_path_ops);

CREATE INDEX IF NOT EXISTS idx_edr_payload_gin
    ON domain_edr USING GIN (payload jsonb_path_ops);

CREATE INDEX IF NOT EXISTS idx_enc_payload_gin
    ON domain_encryption USING GIN (payload jsonb_path_ops);

CREATE INDEX IF NOT EXISTS idx_vuln_payload_gin
    ON domain_vulnerability USING GIN (payload jsonb_path_ops);

-- ============================================================
-- B-TREE INDEXES — COMPLIANCE STATUS FAST-PATH
-- Low-cardinality boolean columns benefit from bitmap scans
-- when combined with GIN indexes via BitmapAnd
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_av_compliant ON domain_av (is_compliant);
CREATE INDEX IF NOT EXISTS idx_patch_compliant ON domain_patch (is_compliant);
CREATE INDEX IF NOT EXISTS idx_edr_compliant ON domain_edr (is_compliant);
CREATE INDEX IF NOT EXISTS idx_enc_compliant ON domain_encryption (is_compliant);
CREATE INDEX IF NOT EXISTS idx_vuln_compliant ON domain_vulnerability (is_compliant);

-- ============================================================
-- B-TREE INDEXES — BATCH TRACING & TEMPORAL
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_av_batch ON domain_av (batch_id);
CREATE INDEX IF NOT EXISTS idx_patch_batch ON domain_patch (batch_id);
CREATE INDEX IF NOT EXISTS idx_edr_batch ON domain_edr (batch_id);
CREATE INDEX IF NOT EXISTS idx_enc_batch ON domain_encryption (batch_id);
CREATE INDEX IF NOT EXISTS idx_vuln_batch ON domain_vulnerability (batch_id);

CREATE INDEX IF NOT EXISTS idx_av_ingested ON domain_av (ingested_at DESC);
CREATE INDEX IF NOT EXISTS idx_patch_ingested ON domain_patch (ingested_at DESC);
CREATE INDEX IF NOT EXISTS idx_edr_ingested ON domain_edr (ingested_at DESC);
CREATE INDEX IF NOT EXISTS idx_enc_ingested ON domain_encryption (ingested_at DESC);
CREATE INDEX IF NOT EXISTS idx_vuln_ingested ON domain_vulnerability (ingested_at DESC);

-- ============================================================
-- B-TREE INDEXES — COMPUTER TABLE
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_computers_name ON computers (computer_name);
CREATE INDEX IF NOT EXISTS idx_computers_serial ON computers (serial_number);
CREATE INDEX IF NOT EXISTS idx_computers_canonical ON computers (canonical_identifier);
CREATE INDEX IF NOT EXISTS idx_computers_last_seen ON computers (last_seen DESC);

-- ============================================================
-- B-TREE INDEXES — EMPLOYEE ALLOCATION (join support)
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_emp_department ON employee_allocations (department);
CREATE INDEX IF NOT EXISTS idx_emp_location ON employee_allocations (current_location);
CREATE INDEX IF NOT EXISTS idx_emp_l3_sbus ON employee_allocations (l3_sbus);
CREATE INDEX IF NOT EXISTS idx_emp_manager ON employee_allocations (work_manager_name);

COMMIT;
