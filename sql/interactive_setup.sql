-- =============================================================================
-- MDP PLC Interactive Table Setup
-- Point lookup optimization for CONSENSUS_UNIQUE_IDENTIFIER
-- Target: sub-500ms response time (expected: sub-100ms warm cache)
-- =============================================================================

USE SCHEMA ISRG_D3_DB.CURATED;

-- =============================================================================
-- Option A: Interactive Table with CLUSTER BY
-- =============================================================================

-- Clustered on CONSENSUS_UNIQUE_IDENTIFIER (numeric, unique per row)
-- Enables min/max partition pruning for point lookups
CREATE INTERACTIVE TABLE ISRG_D3_DB.CURATED.MDP_PLC_ST_IT
  CLUSTER BY (CONSENSUS_UNIQUE_IDENTIFIER)
  AS SELECT * FROM ISRG_D3_DB.CURATED.MDP_PLC_ST;


-- =============================================================================
-- Interactive Warehouse Setup
-- =============================================================================

-- 0.71 GB working set fits entirely in XSMALL cache (~350 GB capacity)
CREATE OR REPLACE INTERACTIVE WAREHOUSE MDP_PLC_IWH
  WAREHOUSE_SIZE = 'XSMALL';

-- Resume warehouse and associate both tables
ALTER WAREHOUSE MDP_PLC_IWH RESUME;

ALTER WAREHOUSE MDP_PLC_IWH
  ADD TABLES (
    ISRG_D3_DB.CURATED.MDP_PLC_ST_IT
  );

-- =============================================================================
-- Verify setup
-- =============================================================================

SHOW WAREHOUSES LIKE 'MDP_PLC_IWH';

SELECT COUNT(*) AS row_count_cluster FROM ISRG_D3_DB.CURATED.MDP_PLC_ST_IT;

-- =============================================================================
-- Test point lookups
-- =============================================================================

USE WAREHOUSE MDP_PLC_IWH;

-- Cluster-based lookup
SELECT * FROM ISRG_D3_DB.CURATED.MDP_PLC_ST_IT
WHERE CONSENSUS_UNIQUE_IDENTIFIER = 8146597745;


-- =============================================================================
-- Cleanup (run when done with POC)
-- =============================================================================
-- ALTER WAREHOUSE MDP_PLC_IWH SUSPEND;
-- DROP TABLE IF EXISTS ISRG_D3_DB.CURATED.MDP_PLC_ST_IT;
-- DROP WAREHOUSE IF EXISTS MDP_PLC_IWH;
