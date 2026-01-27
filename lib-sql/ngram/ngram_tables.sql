-- SPDX-License-Identifier: GPL-2.0-only
--
-- This file is part of Nominatim. (https://nominatim.org)
--
-- Copyright (C) 2026 by the Nominatim developer community.
-- For a full list of authors see the git log.

-- N-gram substring search table
-- This table enables efficient substring matching for place names using n-grams.
--
-- Design rationale:
-- - Supports both prefix matching (edge n-grams) and substring matching (full n-grams)
-- - For a place name like "Kinshasa", generates:
--   * Trigrams: "Kin", "ins", "nsh", "sha", "has", "asa"
--   * 4-grams: "Kins", "insh", "nsha", "shas", "hasa"
--   * 5-grams: "Kinsh", "insha", "nshasa", etc.
--   * Up to the full word length
-- - This allows finding "Kinshasa" when searching for:
--   * "nsh" (substring match)
--   * "insha" (substring match)
--   * "Kin" (prefix match)
--
-- Storage considerations:
-- For 59,351 unique place names averaging 25 characters each:
-- - Each name generates approximately (length - 2) trigrams + (length - 3) 4-grams + ...
-- - Average n-grams per name: ~200-300 entries
-- - Total expected rows: ~12-18 million n-gram entries
-- - With B-tree index: ~2-3 GB storage requirement

DROP TABLE IF EXISTS place_ngrams;
CREATE TABLE place_ngrams (
  -- The n-gram substring (3 to N characters)
  -- Stored in lowercase for case-insensitive matching
  ngram TEXT NOT NULL,

  -- Foreign key reference to placex.place_id
  -- Links back to the original place for retrieving full details
  place_id BIGINT NOT NULL,

  -- Denormalized place name for quick result display
  -- Avoids JOIN with placex table during search
  place_name TEXT NOT NULL,

  -- Ranking score for result ordering (lower = better)
  -- Calculated based on:
  -- - Place importance (from placex.importance)
  -- - Population/size (from rank_search, rank_address)
  -- - N-gram position in name (prefix matches score higher)
  -- - N-gram length (longer matches score higher)
  rank INTEGER NOT NULL DEFAULT 30,

  -- Length of the n-gram (stored for optimization)
  -- Allows filtering by minimum match length
  ngram_length SMALLINT NOT NULL,

  -- Position of n-gram in the original name (0-based)
  -- 0 = prefix match, which gets higher priority
  position SMALLINT NOT NULL DEFAULT 0
) {{db.tablespace.search_data}};

-- Primary index for n-gram lookups
-- B-tree index provides efficient prefix and exact match queries
-- Supports queries like: WHERE ngram = 'kin' OR ngram LIKE 'kinsh%'
CREATE INDEX idx_place_ngrams_ngram
  ON place_ngrams USING BTREE (ngram) {{db.tablespace.search_index}};

-- Composite index for n-gram lookup with ranking
-- Optimizes queries that filter by n-gram and order by rank
-- Supports: WHERE ngram = 'xyz' ORDER BY rank, position
CREATE INDEX idx_place_ngrams_ngram_rank
  ON place_ngrams USING BTREE (ngram, rank, position) {{db.tablespace.search_index}};

-- Index on place_id for reverse lookups
-- Used when updating or deleting n-grams for a specific place
-- Supports: DELETE FROM place_ngrams WHERE place_id = ?
CREATE INDEX idx_place_ngrams_place_id
  ON place_ngrams USING BTREE (place_id) {{db.tablespace.search_index}};

-- GIN index for array operations (optional, for advanced queries)
-- Useful if we extend to support multi-word n-gram matching
-- Can be used with array_agg for matching multiple n-grams in a single query
-- Example: WHERE '{kin,sha,asa}'::text[] <@ array_agg(ngram)
CREATE INDEX idx_place_ngrams_gin_ngram
  ON place_ngrams USING GIN (ngram gin_trgm_ops) {{db.tablespace.search_index}};

-- Partial index for prefix matches (position = 0)
-- Optimizes common case where users search from the beginning of names
-- Reduces index size and improves query performance for prefix searches
CREATE INDEX idx_place_ngrams_prefix
  ON place_ngrams USING BTREE (ngram, rank) {{db.tablespace.search_index}}
  WHERE position = 0;

-- Grant read access to web user for API queries
GRANT SELECT ON place_ngrams TO "{{config.DATABASE_WEBUSER}}";

-- Statistics target for query planner
-- Higher value (100-200) improves query planning for this high-cardinality table
ALTER TABLE place_ngrams ALTER COLUMN ngram SET STATISTICS 200;
ALTER TABLE place_ngrams ALTER COLUMN rank SET STATISTICS 100;

-- Optional: Add constraints for data validation
-- Uncomment if strict validation is desired
-- ALTER TABLE place_ngrams ADD CONSTRAINT check_ngram_length
--   CHECK (ngram_length >= 3 AND ngram_length <= 100);
-- ALTER TABLE place_ngrams ADD CONSTRAINT check_position_nonnegative
--   CHECK (position >= 0);
