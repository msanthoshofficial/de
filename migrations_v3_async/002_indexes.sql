-- ============================================================
-- Migration 002 V3: Async Indexing Strategy
-- ============================================================

BEGIN;

-- ============================================================
-- GIN INDEXES — JSONB DYNAMIC FILTERING
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_cca_attrs_gin ON canonical_computer_attributes USING GIN (attributes jsonb_path_ops);
CREATE INDEX IF NOT EXISTS idx_av_payload_gin ON domain_av USING GIN (payload jsonb_path_ops);
CREATE INDEX IF NOT EXISTS idx_patch_payload_gin ON domain_patch USING GIN (payload jsonb_path_ops);
CREATE INDEX IF NOT EXISTS idx_edr_payload_gin ON domain_edr USING GIN (payload jsonb_path_ops);
CREATE INDEX IF NOT EXISTS idx_enc_payload_gin ON domain_encryption USING GIN (payload jsonb_path_ops);
CREATE INDEX IF NOT EXISTS idx_vuln_payload_gin ON domain_vulnerability USING GIN (payload jsonb_path_ops);

-- ============================================================
-- B-TREE INDEXES — COMPLIANCE FAST-PATH
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_v3_av_compliant ON domain_av (is_compliant);
CREATE INDEX IF NOT EXISTS idx_v3_patch_compliant ON domain_patch (is_compliant);
CREATE INDEX IF NOT EXISTS idx_v3_edr_compliant ON domain_edr (is_compliant);
CREATE INDEX IF NOT EXISTS idx_v3_enc_compliant ON domain_encryption (is_compliant);
CREATE INDEX IF NOT EXISTS idx_v3_vuln_compliant ON domain_vulnerability (is_compliant);

-- ============================================================
-- B-TREE INDEXES — ASYNC TEMPORAL OBSERVABILITY TRACKING
-- Used by the UI to quickly identify stale asset records per domain
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_v3_av_last_updated ON domain_av (source_last_updated DESC);
CREATE INDEX IF NOT EXISTS idx_v3_patch_last_updated ON domain_patch (source_last_updated DESC);
CREATE INDEX IF NOT EXISTS idx_v3_edr_last_updated ON domain_edr (source_last_updated DESC);
CREATE INDEX IF NOT EXISTS idx_v3_enc_last_updated ON domain_encryption (source_last_updated DESC);
CREATE INDEX IF NOT EXISTS idx_v3_vuln_last_updated ON domain_vulnerability (source_last_updated DESC);

COMMIT;
