# MDP PLC Interactive Table - Design Document

## Overview

This document captures the design decisions, criteria, and analysis for optimizing point lookup queries on the `MDP_PLC_ST` table using Snowflake Interactive Tables and Interactive Warehouses.

## Requirements

| Requirement | Target |
|-------------|--------|
| Query pattern | Point lookup: `WHERE CONSENSUS_UNIQUE_IDENTIFIER = <value>` |
| Response time | Sub-500ms (stretch goal: sub-100ms) |
| Concurrency | Dashboard-level (multiple simultaneous users) |
| Data freshness | Static (batch-loaded, no streaming) |
| Table size | 20,000,000 rows / 0.71 GB |

## Source table profile

**Table**: `ISRG_D3_DB.CURATED.MDP_PLC_ST`

| Property | Value |
|----------|-------|
| Row count | 20,000,000 |
| Storage size | 0.71 GB |
| Distinct `CONSENSUS_UNIQUE_IDENTIFIER` values | 20,000,000 (unique) |
| Column type | NUMBER |
| Value range | 8,146,597,745 - 9,223,371,420,611,404,425 |

The table contains 24 columns including several VARIANT (JSON) columns storing serialized manufacturing linkage data.

## Design decisions

### 1. Why Interactive Tables (not standard tables + Search Optimization)

| Option | Pros | Cons |
|--------|------|------|
| Standard table + SOS | No always-on warehouse cost, search indexes handle point lookups well | Cold-start latency, no guaranteed sub-second SLA, SOS has indexing lag |
| Interactive table + Interactive WH | Guaranteed sub-second via in-memory cache, predictable latency, purpose-built for this pattern | Always-on cost (1 credit/hr XSMALL), clustering key is immutable |

**Decision**: Interactive table. The sub-500ms hard requirement rules out approaches with variable cold-start latency. Interactive warehouses hold the working set in memory and provide consistent sub-100ms reads for cached data.

### 2. Clustering key selection

**Candidate analysis:**

| Column | Cardinality | Filter type | Score | Notes |
|--------|-------------|-------------|-------|-------|
| `CONSENSUS_UNIQUE_IDENTIFIER` | 20M (unique) | Equality (point lookup) | -3 (unique ID penalty) | Only filter column in the workload |
| `LINK_TYPE` | 4 | None | N/A | Not filtered |
| `LOWER_PARTCLASS` | 2 | None | N/A | Not filtered |
| `LINKAGE_LAST_UPDATED` | ~20M | None | N/A | Not filtered |

**Problem**: The only filter column (`CONSENSUS_UNIQUE_IDENTIFIER`) is a unique numeric ID - normally an anti-signal for clustering because unique keys cause excessive micro-partition fragmentation and reclustering overhead.

**Why we cluster on it anyway:**

1. **It is the sole filter column** - no alternative clustering candidate exists. Interactive tables require a `CLUSTER BY` clause.
2. **Numeric type enables min/max pruning** - unlike VARCHAR UUIDs, numeric columns produce contiguous ranges per micro-partition when clustered. Snowflake tracks min/max per partition, so a point lookup `WHERE id = X` prunes to exactly 1-2 micro-partitions out of hundreds.
3. **Table is small** (0.71 GB) - the entire dataset fits in XSMALL interactive warehouse cache (~350 GB capacity). Even with suboptimal pruning, the scan completes in microseconds from cache.
4. **Reclustering is free** for interactive tables (included in platform cost, not billed as serverless credits). The overhead concern for unique keys is neutralized.

**Decision**: `CLUSTER BY (CONSENSUS_UNIQUE_IDENTIFIER)`

### 3. Warehouse sizing

| Working set | Table size | Recommended |
|-------------|-----------|-------------|
| Entire table (no time filter) | 0.71 GB | XSMALL (covers up to 350 GB) |

The full 0.71 GB dataset is the working set since there's no time-based filtering. XSMALL provides ~350 GB of cache capacity - nearly 500x headroom above the current table size.

**Decision**: XSMALL interactive warehouse.

### 4. Static vs dynamic (TARGET_LAG)

The source table `MDP_PLC_ST` is batch-loaded synthetic data with no continuous ingestion pipeline. There is no upstream source that changes.

**Decision**: Static CTAS (no TARGET_LAG). If the source data needs periodic refresh, convert to dynamic with `TARGET_LAG = '5 minutes'` and assign a standard warehouse for refresh operations.

### 5. Fallback warehouse

Fallback warehouses handle queries that exceed the 5-second interactive timeout by transparently retrying on a standard warehouse.

For a 0.71 GB table with point lookups, no query will approach 5 seconds. Fallback is unnecessary.

**Decision**: No fallback warehouse.

## Expected performance characteristics

| Metric | Expected value |
|--------|---------------|
| Point lookup latency (warm cache) | 10-80ms |
| Point lookup latency (cold, first query after resume) | 200-500ms |
| Cache warm-up time after RESUME | 30-60 seconds for full table |
| Micro-partitions scanned per point lookup | 1-2 (out of ~50-100 total) |
| Pruning efficiency | >98% |

## Cost analysis

| Component | Cost |
|-----------|------|
| Interactive warehouse (XSMALL, always-on) | 1 credit/hour = 24 credits/day |
| Reclustering | Included (free for interactive tables) |
| Storage (interactive table copy) | ~0.71 GB additional storage |

**Note**: Interactive warehouses do not auto-suspend. For a POC/demo environment, manually suspend during off-hours:
```sql
ALTER WAREHOUSE MDP_PLC_IWH SUSPEND;
-- Resume when needed:
ALTER WAREHOUSE MDP_PLC_IWH RESUME;
```

## Architecture

```
                    +---------------------------+
                    |   Application / Dashboard |
                    +------------+--------------+
                                 |
                    SELECT * FROM MDP_PLC_ST_IT
                    WHERE CONSENSUS_UNIQUE_IDENTIFIER = ?
                                 |
                    +------------v--------------+
                    |   Interactive Warehouse   |
                    |      MDP_PLC_IWH          |
                    |      (XSMALL)             |
                    |                           |
                    |   [In-Memory Cache]       |
                    |   Full 0.71 GB dataset    |
                    +------------+--------------+
                                 |
                    +------------v--------------+
                    |   Interactive Table       |
                    |   MDP_PLC_ST_IT           |
                    |   CLUSTER BY              |
                    |   (CONSENSUS_UNIQUE_ID)   |
                    +---------------------------+
                                 |
                    +------------v--------------+
                    |   Source Table            |
                    |   MDP_PLC_ST             |
                    |   (20M rows, 0.71 GB)    |
                    +---------------------------+
```

## Implementation

See `sql/interactive_setup.sql` for the full DDL script.

## Validation plan

1. **Functional**: Confirm row count matches source (20M rows)
2. **Performance**: Run 5+ point lookups, verify all complete under 500ms
3. **Pruning**: After 4-6 hours, query `SNOWFLAKE.ACCOUNT_USAGE.TABLE_QUERY_PRUNING_HISTORY` to confirm >98% partition pruning
4. **Correctness**: Spot-check 3-5 specific IDs against source table to confirm data integrity

## Risks and mitigations

| Risk | Likelihood | Mitigation |
|------|-----------|------------|
| Always-on cost for POC | High | Document suspend/resume commands; suspend outside demo windows |
| Clustering key needs change later | Low | Table is small enough to recreate quickly (<1 min) |
| Data needs refresh from upstream | Medium | Convert to dynamic with `TARGET_LAG = '5 minutes'` when pipeline is ready |
