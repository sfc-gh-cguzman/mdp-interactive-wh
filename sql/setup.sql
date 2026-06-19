-- =============================================================================
-- MDP PLC Setup
-- 1. Ingest seed CSV (10 rows) into mdp_plc
-- 2. Generate 20M synthetic rows from the seed table
-- =============================================================================

USE SCHEMA ISRG_D3_DB.CURATED;

-- =============================================================================
-- Step 1: Ingest CSV seed data into mdp_plc
-- =============================================================================

-- Create the seed table
CREATE OR REPLACE TABLE ISRG_D3_DB.CURATED.MDP_PLC (
    CONSENSUS_UNIQUE_IDENTIFIER NUMBER,
    ALL_OBSERVED_UIDS VARIANT,
    LOWER_TIER_IDS VARIANT,
    UPPER_TIER_IDS VARIANT,
    LOWER_SERIAL_NUMBERS VARIANT,
    UPPER_SERIAL_NUMBERS VARIANT,
    LOWER_SERIAL_NUMBERS_DETAIL VARIANT,
    UPPER_SERIAL_NUMBERS_DETAIL VARIANT,
    FINAL_LOWER_SERIAL_NUMBER VARCHAR,
    FINAL_UPPER_SERIAL_NUMBER VARCHAR,
    LOWER_PART_NUMBERS VARIANT,
    LOWER_PARTCLASS VARCHAR,
    UPPER_PART_NUMBERS VARIANT,
    UPPER_PARTCLASS VARCHAR,
    LOWER_WORK_ORDER_NUMBERS VARIANT,
    UPPER_WORK_ORDER_NUMBERS VARIANT,
    WORK_ORDERS_DETAIL VARIANT,
    SERIAL_UID_RESOLUTION VARIANT,
    LOWER_TIER_COUNT NUMBER,
    UPPER_TIER_COUNT NUMBER,
    CONSENSUS_CONFIDENCE FLOAT,
    LINK_TYPE VARCHAR,
    DEDUP_STATUS VARCHAR,
    LINKAGE_LAST_UPDATED TIMESTAMP_TZ
);

-- Create a stage and upload the CSV
CREATE OR REPLACE STAGE ISRG_D3_DB.CURATED.mdp_plc_stage;

PUT 'file:///Users/cguzman/dev/isrg-scratch/mdp-interactive/data/Manage PLC Tables_2026-06-18-1353.csv'
    @ISRG_D3_DB.CURATED.mdp_plc_stage
    AUTO_COMPRESS=FALSE OVERWRITE=TRUE;

-- Load CSV into the seed table
-- CSV has multi-line JSON in quoted fields, handled by FIELD_OPTIONALLY_ENCLOSED_BY
COPY INTO ISRG_D3_DB.CURATED.MDP_PLC
FROM '@ISRG_D3_DB.CURATED.mdp_plc_stage/Manage PLC Tables_2026-06-18-1353.csv'
FILE_FORMAT = (
    TYPE = 'CSV'
    FIELD_OPTIONALLY_ENCLOSED_BY = '"'
    SKIP_HEADER = 1
    FIELD_DELIMITER = ','
    ESCAPE_UNENCLOSED_FIELD = NONE
)
FORCE = TRUE;

-- Cleanup staging objects
DROP STAGE IF EXISTS ISRG_D3_DB.CURATED.mdp_plc_stage;

-- Verify seed data
SELECT COUNT(*) AS seed_rows FROM mdp_plc;

-- =============================================================================
-- Step 2: Generate 20M synthetic records from the 10-row seed
-- =============================================================================

-- Generate 20M synthetic records
-- Cross joins 10 seed rows x 2M sequence rows = 20M
-- CONSENSUS_UNIQUE_IDENTIFIER is guaranteed unique via HASH(sequence * 10 + row_number)
CREATE OR REPLACE TABLE ISRG_D3_DB.CURATED.MDP_PLC_ST AS
WITH src AS (
    SELECT *, ROW_NUMBER() OVER (ORDER BY CONSENSUS_UNIQUE_IDENTIFIER) AS rn
    FROM ISRG_D3_DB.CURATED.MDP_PLC
),
seq AS (
    SELECT SEQ4() AS i
    FROM TABLE(GENERATOR(ROWCOUNT => 2000000))
)
SELECT
    ABS(HASH(s.i * 10 + src.rn))            AS CONSENSUS_UNIQUE_IDENTIFIER,
    src.ALL_OBSERVED_UIDS,
    src.LOWER_TIER_IDS,
    src.UPPER_TIER_IDS,
    src.LOWER_SERIAL_NUMBERS,
    src.UPPER_SERIAL_NUMBERS,
    src.LOWER_SERIAL_NUMBERS_DETAIL,
    src.UPPER_SERIAL_NUMBERS_DETAIL,
    src.FINAL_LOWER_SERIAL_NUMBER,
    src.FINAL_UPPER_SERIAL_NUMBER,
    src.LOWER_PART_NUMBERS,
    src.LOWER_PARTCLASS,
    src.UPPER_PART_NUMBERS,
    src.UPPER_PARTCLASS,
    src.LOWER_WORK_ORDER_NUMBERS,
    src.UPPER_WORK_ORDER_NUMBERS,
    src.WORK_ORDERS_DETAIL,
    src.SERIAL_UID_RESOLUTION,
    src.LOWER_TIER_COUNT,
    src.UPPER_TIER_COUNT,
    src.CONSENSUS_CONFIDENCE,
    src.LINK_TYPE,
    src.DEDUP_STATUS,
    DATEADD('second', UNIFORM(-86400*365, 0, RANDOM()), src.LINKAGE_LAST_UPDATED) AS LINKAGE_LAST_UPDATED
FROM seq s
CROSS JOIN src;

-- Verify
SELECT
    COUNT(*)                                AS total_rows,
    COUNT(DISTINCT CONSENSUS_UNIQUE_IDENTIFIER) AS distinct_ids
FROM ISRG_D3_DB.CURATED.MDP_PLC_ST;
