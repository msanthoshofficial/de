-- ============================================================
-- Migration 004: Materialized Views for Live Dashboard
-- All views support REFRESH CONCURRENTLY (zero-downtime)
-- ============================================================

BEGIN;

-- ============================================================
-- 1. LIVE COMPLIANCE SUMMARY
-- Joins all 5 domain tables with computer identity + attributes
-- This is the PRIMARY query target for the "Today" dashboard
-- ============================================================
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_live_compliance_summary AS
SELECT
    c.computer_id,
    c.computer_name,
    c.serial_number,
    c.canonical_identifier,
    c.last_seen,

    -- Per-domain compliance
    COALESCE(av.is_compliant, FALSE)    AS av_compliant,
    COALESCE(p.is_compliant, FALSE)     AS patch_compliant,
    COALESCE(edr.is_compliant, FALSE)   AS edr_compliant,
    COALESCE(enc.is_compliant, FALSE)   AS encryption_compliant,
    COALESCE(v.is_compliant, FALSE)     AS vuln_compliant,

    -- Overall compliance (ALL domains must pass)
    (COALESCE(av.is_compliant, FALSE)
     AND COALESCE(p.is_compliant, FALSE)
     AND COALESCE(edr.is_compliant, FALSE)
     AND COALESCE(enc.is_compliant, FALSE)
     AND COALESCE(v.is_compliant, FALSE))   AS overall_compliant,

    -- Domain details for drill-down
    av.av_product,
    av.real_time_status                      AS av_real_time,
    av.last_full_scan                        AS av_last_scan,

    p.pending_patches,
    p.critical_patches,
    p.last_patch_scan,

    edr.edr_product,
    edr.agent_status                         AS edr_agent_status,
    edr.last_heartbeat                       AS edr_last_heartbeat,

    enc.encryption_status,
    enc.encrypted_drives,
    enc.total_drives,

    v.critical_count                         AS vuln_critical,
    v.high_count                             AS vuln_high,
    v.medium_count                           AS vuln_medium,
    v.low_count                              AS vuln_low,

    -- Canonical attributes for dynamic filtering
    COALESCE(cca.attributes, '{}')::JSONB    AS attributes,

    -- Latest batch tracking
    GREATEST(
        av.ingested_at, p.ingested_at, edr.ingested_at,
        enc.ingested_at, v.ingested_at
    )                                         AS last_ingested_at

FROM computers c
LEFT JOIN domain_av av            ON av.computer_id = c.computer_id
LEFT JOIN domain_patch p          ON p.computer_id = c.computer_id
LEFT JOIN domain_edr edr          ON edr.computer_id = c.computer_id
LEFT JOIN domain_encryption enc   ON enc.computer_id = c.computer_id
LEFT JOIN domain_vulnerability v  ON v.computer_id = c.computer_id
LEFT JOIN canonical_computer_attributes cca ON cca.computer_id = c.computer_id
WITH NO DATA;

-- REQUIRED for REFRESH CONCURRENTLY
CREATE UNIQUE INDEX idx_mv_live_pk
    ON mv_live_compliance_summary (computer_id);

-- Dynamic filtering on materialized view
CREATE INDEX idx_mv_live_attrs_gin
    ON mv_live_compliance_summary USING GIN (attributes jsonb_path_ops);

-- Fast compliance aggregation
CREATE INDEX idx_mv_live_overall
    ON mv_live_compliance_summary (overall_compliant);
CREATE INDEX idx_mv_live_av
    ON mv_live_compliance_summary (av_compliant);
CREATE INDEX idx_mv_live_patch
    ON mv_live_compliance_summary (patch_compliant);
CREATE INDEX idx_mv_live_edr
    ON mv_live_compliance_summary (edr_compliant);
CREATE INDEX idx_mv_live_enc
    ON mv_live_compliance_summary (encryption_compliant);
CREATE INDEX idx_mv_live_vuln
    ON mv_live_compliance_summary (vuln_compliant);

-- Computer name search
CREATE INDEX idx_mv_live_name
    ON mv_live_compliance_summary (computer_name);

COMMENT ON MATERIALIZED VIEW mv_live_compliance_summary IS
    'Pre-joined live compliance state of all assets. Refresh after each ingestion cycle.';

-- ============================================================
-- 2. AGGREGATE COUNTS VIEW
-- Single-row summary for dashboard header KPI tiles
-- ============================================================
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_compliance_counts AS
SELECT
    COUNT(*)                                            AS total_assets,
    COUNT(*) FILTER (WHERE overall_compliant)            AS compliant_count,
    COUNT(*) FILTER (WHERE NOT overall_compliant)        AS non_compliant_count,

    -- Per-domain breakdown
    COUNT(*) FILTER (WHERE av_compliant)                 AS av_compliant_count,
    COUNT(*) FILTER (WHERE NOT av_compliant)             AS av_non_compliant_count,
    COUNT(*) FILTER (WHERE patch_compliant)              AS patch_compliant_count,
    COUNT(*) FILTER (WHERE NOT patch_compliant)          AS patch_non_compliant_count,
    COUNT(*) FILTER (WHERE edr_compliant)                AS edr_compliant_count,
    COUNT(*) FILTER (WHERE NOT edr_compliant)            AS edr_non_compliant_count,
    COUNT(*) FILTER (WHERE encryption_compliant)         AS enc_compliant_count,
    COUNT(*) FILTER (WHERE NOT encryption_compliant)     AS enc_non_compliant_count,
    COUNT(*) FILTER (WHERE vuln_compliant)               AS vuln_compliant_count,
    COUNT(*) FILTER (WHERE NOT vuln_compliant)           AS vuln_non_compliant_count,

    -- Compliance rate percentages
    ROUND(100.0 * COUNT(*) FILTER (WHERE overall_compliant) / NULLIF(COUNT(*), 0), 2)
        AS overall_compliance_pct,
    ROUND(100.0 * COUNT(*) FILTER (WHERE av_compliant) / NULLIF(COUNT(*), 0), 2)
        AS av_compliance_pct,
    ROUND(100.0 * COUNT(*) FILTER (WHERE patch_compliant) / NULLIF(COUNT(*), 0), 2)
        AS patch_compliance_pct,

    NOW() AS refreshed_at
FROM mv_live_compliance_summary
WITH NO DATA;

-- Unique index for CONCURRENTLY (single-row view uses refreshed_at)
CREATE UNIQUE INDEX idx_mv_counts_pk
    ON mv_compliance_counts (refreshed_at);

COMMENT ON MATERIALIZED VIEW mv_compliance_counts IS
    'Single-row KPI summary. Derives from mv_live_compliance_summary.';

-- ============================================================
-- 3. DOMAIN BREAKDOWN VIEW
-- Per-domain compliance grouped by key attributes
-- ============================================================
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_domain_breakdown AS
SELECT
    'av'::TEXT AS domain,
    av_compliant AS is_compliant,
    attributes->>'department' AS department,
    attributes->>'os' AS os_type,
    attributes->>'location' AS location,
    COUNT(*) AS asset_count
FROM mv_live_compliance_summary
GROUP BY av_compliant, attributes->>'department', attributes->>'os', attributes->>'location'

UNION ALL

SELECT
    'patch'::TEXT,
    patch_compliant,
    attributes->>'department',
    attributes->>'os',
    attributes->>'location',
    COUNT(*)
FROM mv_live_compliance_summary
GROUP BY patch_compliant, attributes->>'department', attributes->>'os', attributes->>'location'

UNION ALL

SELECT
    'edr'::TEXT,
    edr_compliant,
    attributes->>'department',
    attributes->>'os',
    attributes->>'location',
    COUNT(*)
FROM mv_live_compliance_summary
GROUP BY edr_compliant, attributes->>'department', attributes->>'os', attributes->>'location'

UNION ALL

SELECT
    'encryption'::TEXT,
    encryption_compliant,
    attributes->>'department',
    attributes->>'os',
    attributes->>'location',
    COUNT(*)
FROM mv_live_compliance_summary
GROUP BY encryption_compliant, attributes->>'department', attributes->>'os', attributes->>'location'

UNION ALL

SELECT
    'vulnerability'::TEXT,
    vuln_compliant,
    attributes->>'department',
    attributes->>'os',
    attributes->>'location',
    COUNT(*)
FROM mv_live_compliance_summary
GROUP BY vuln_compliant, attributes->>'department', attributes->>'os', attributes->>'location'
WITH NO DATA;

CREATE UNIQUE INDEX idx_mv_breakdown_pk
    ON mv_domain_breakdown (domain, is_compliant, department, os_type, location);

CREATE INDEX idx_mv_breakdown_domain
    ON mv_domain_breakdown (domain);

COMMENT ON MATERIALIZED VIEW mv_domain_breakdown IS
    'Pre-aggregated domain compliance by department, OS, and location.';

COMMIT;
