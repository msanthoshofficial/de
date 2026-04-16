-- ============================================================
-- Migration 004 V3: Live "Standard" Views (Real-Time)
-- Replaces Materialized Views to allow instantaneous reads
-- reflecting continuous asynchronous writes without locking
-- ============================================================

BEGIN;

-- ============================================================
-- 1. REAL-TIME LIVE COMPLIANCE STATUS VIEW
-- Standard views are fully real-time. Joins rely entirely upon
-- base-table b-tree indexing.
-- ============================================================
CREATE OR REPLACE VIEW vw_live_compliance_summary AS
SELECT
    c.computer_id,
    c.computer_name,
    c.serial_number,
    c.canonical_identifier,

    -- Per-domain compliance
    COALESCE(av.is_compliant, FALSE)    AS av_compliant,
    COALESCE(p.is_compliant, FALSE)     AS patch_compliant,
    COALESCE(edr.is_compliant, FALSE)   AS edr_compliant,
    COALESCE(enc.is_compliant, FALSE)   AS encryption_compliant,
    COALESCE(v.is_compliant, FALSE)     AS vuln_compliant,

    -- Overall compliance computation on the fly
    (COALESCE(av.is_compliant, FALSE)
     AND COALESCE(p.is_compliant, FALSE)
     AND COALESCE(edr.is_compliant, FALSE)
     AND COALESCE(enc.is_compliant, FALSE)
     AND COALESCE(v.is_compliant, FALSE)) AS overall_compliant,

    -- Domain visibility data (Async status indicators!)
    av.source_last_updated    AS av_last_updated,
    p.source_last_updated     AS patch_last_updated,
    edr.source_last_updated   AS edr_last_updated,
    enc.source_last_updated   AS enc_last_updated,
    v.source_last_updated     AS vuln_last_updated,

    -- Payload dynamic filtering JSONB
    COALESCE(cca.attributes, '{}')::JSONB AS attributes

FROM computers c
LEFT JOIN domain_av av            ON av.computer_id = c.computer_id
LEFT JOIN domain_patch p          ON p.computer_id = c.computer_id
LEFT JOIN domain_edr edr          ON edr.computer_id = c.computer_id
LEFT JOIN domain_encryption enc   ON enc.computer_id = c.computer_id
LEFT JOIN domain_vulnerability v  ON v.computer_id = c.computer_id
LEFT JOIN canonical_computer_attributes cca ON cca.computer_id = c.computer_id;


-- ============================================================
-- 2. DOMAIN REFRESH OBSERVABILITY VIEW
-- Allows dashboard to show "EDR updated 2 mins ago" 
-- calculating the MAX time independent pipelines touched domains
-- ============================================================
CREATE OR REPLACE VIEW vw_ingestion_health AS
SELECT 
    'Antivirus' AS domain_name, 
    MAX(source_last_updated) AS last_processed_record,
    COUNT(*) AS total_assets
FROM domain_av
UNION ALL
SELECT 'Patch', MAX(source_last_updated), COUNT(*) FROM domain_patch
UNION ALL
SELECT 'EDR', MAX(source_last_updated), COUNT(*) FROM domain_edr
UNION ALL
SELECT 'Encryption', MAX(source_last_updated), COUNT(*) FROM domain_encryption
UNION ALL
SELECT 'Vulnerability', MAX(source_last_updated), COUNT(*) FROM domain_vulnerability;

COMMIT;
