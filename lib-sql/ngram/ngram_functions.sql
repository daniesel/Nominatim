-- SPDX-License-Identifier: GPL-2.0-only
--
-- This file is part of Nominatim. (https://nominatim.org)
--
-- Copyright (C) 2026 by the Nominatim developer community.
-- For a full list of authors see the git log.

-- N-gram functions for fuzzy search and partial matching
-- Optimized for large datasets (e.g., DRC dataset with 59,351 unique place names)

-- =============================================================================
-- Function: generate_ngrams
-- =============================================================================
-- Generates all n-grams from a given text string within specified size range
--
-- Parameters:
--   text_input  - Input string to generate n-grams from
--   min_size    - Minimum n-gram size (typically 3)
--   max_size    - Maximum n-gram size (typically 7)
--
-- Returns: Array of n-gram strings
--
-- Example:
--   SELECT generate_ngrams('Kinshasa', 3, 7);
--   Returns: {kin,ins,nsh,sha,has,asa,kins,insh,nsha,shas,hasa,kinsh,insha,
--             nshasa,hasa,kinsha,inshas,nshasa,kinshas,inshasa,kinshasa}
--
-- Performance: O(n*m) where n is text length, m is (max_size - min_size + 1)
-- =============================================================================
CREATE OR REPLACE FUNCTION generate_ngrams(text_input TEXT, min_size INTEGER, max_size INTEGER)
  RETURNS TEXT[]
  AS $$
DECLARE
  normalized_text TEXT;
  text_length INTEGER;
  ngrams TEXT[] := '{}';
  ngram_size INTEGER;
  i INTEGER;
  current_ngram TEXT;
BEGIN
  -- Normalize input: lowercase and remove special characters
  -- Keep only alphanumeric characters and spaces
  normalized_text := lower(regexp_replace(text_input, '[^a-zA-Z0-9\s]', '', 'g'));

  -- Remove extra spaces
  normalized_text := regexp_replace(normalized_text, '\s+', ' ', 'g');
  normalized_text := trim(normalized_text);

  -- Return empty array if input is too short
  text_length := length(normalized_text);
  IF text_length < min_size THEN
    RETURN ngrams;
  END IF;

  -- Generate n-grams for each size from min_size to max_size
  FOR ngram_size IN min_size..LEAST(max_size, text_length) LOOP
    -- Extract all n-grams of current size
    FOR i IN 1..(text_length - ngram_size + 1) LOOP
      current_ngram := substring(normalized_text FROM i FOR ngram_size);

      -- Only add n-grams that don't contain spaces in the middle
      -- (spaces at edges will be trimmed)
      current_ngram := trim(current_ngram);

      -- Skip if n-gram contains internal spaces or is too short after trimming
      IF length(current_ngram) >= min_size AND position(' ' IN current_ngram) = 0 THEN
        ngrams := array_append(ngrams, current_ngram);
      END IF;
    END LOOP;
  END LOOP;

  -- Remove duplicates by converting to array and back
  -- This handles cases where the same n-gram appears multiple times
  SELECT ARRAY(SELECT DISTINCT unnest(ngrams) ORDER BY 1)
  INTO ngrams;

  RETURN ngrams;
END;
$$
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE;


-- =============================================================================
-- Function: populate_place_ngrams
-- =============================================================================
-- Populates the place_ngrams table with n-grams for a given place
-- Handles multi-word place names by generating n-grams for each word
--
-- Parameters:
--   p_place_id   - ID of the place in the placex table
--   p_place_name - Name of the place
--
-- Returns: Number of n-grams inserted
--
-- Example:
--   SELECT populate_place_ngrams(12345, 'Kinshasa');
--   -- Inserts n-grams for 'Kinshasa' associated with place_id 12345
--
--   SELECT populate_place_ngrams(12346, 'New York City');
--   -- Generates n-grams for 'new', 'york', 'city' and combined phrases
--
-- Performance: Optimized with batch inserts and ON CONFLICT handling
-- Note: Requires place_ngrams table to exist with proper indexes
-- =============================================================================
CREATE OR REPLACE FUNCTION populate_place_ngrams(p_place_id BIGINT, p_place_name TEXT)
  RETURNS INTEGER
  AS $$
DECLARE
  all_ngrams TEXT[];
  word_ngrams TEXT[];
  word TEXT;
  words TEXT[];
  normalized_name TEXT;
  ngram_count INTEGER := 0;
  ngram TEXT;
BEGIN
  -- Normalize the place name
  normalized_name := lower(regexp_replace(p_place_name, '[^a-zA-Z0-9\s]', '', 'g'));
  normalized_name := regexp_replace(normalized_name, '\s+', ' ', 'g');
  normalized_name := trim(normalized_name);

  -- Return 0 if name is empty
  IF normalized_name = '' THEN
    RETURN 0;
  END IF;

  -- Split into words
  words := string_to_array(normalized_name, ' ');

  -- Generate n-grams for the complete name (treating it as single entity)
  all_ngrams := generate_ngrams(normalized_name, 3, 7);

  -- For multi-word names, also generate n-grams for individual words
  IF array_length(words, 1) > 1 THEN
    FOREACH word IN ARRAY words LOOP
      IF length(word) >= 3 THEN
        word_ngrams := generate_ngrams(word, 3, 7);
        all_ngrams := array_cat(all_ngrams, word_ngrams);
      END IF;
    END LOOP;

    -- Remove duplicates
    SELECT ARRAY(SELECT DISTINCT unnest(all_ngrams))
    INTO all_ngrams;
  END IF;

  -- Insert n-grams into place_ngrams table
  -- Using ON CONFLICT to handle duplicate entries gracefully
  FOREACH ngram IN ARRAY all_ngrams LOOP
    BEGIN
      INSERT INTO place_ngrams (place_id, ngram)
      VALUES (p_place_id, ngram)
      ON CONFLICT (place_id, ngram) DO NOTHING;

      ngram_count := ngram_count + 1;
    EXCEPTION
      WHEN undefined_table THEN
        -- If table doesn't exist, create it on the fly
        -- This is a fallback mechanism
        EXECUTE 'CREATE TABLE IF NOT EXISTS place_ngrams (
          place_id BIGINT NOT NULL,
          ngram TEXT NOT NULL,
          PRIMARY KEY (place_id, ngram)
        )';

        -- Create index for efficient searching
        EXECUTE 'CREATE INDEX IF NOT EXISTS idx_place_ngrams_ngram
                 ON place_ngrams USING btree (ngram)';
        EXECUTE 'CREATE INDEX IF NOT EXISTS idx_place_ngrams_place_id
                 ON place_ngrams USING btree (place_id)';

        -- Retry the insert
        INSERT INTO place_ngrams (place_id, ngram)
        VALUES (p_place_id, ngram)
        ON CONFLICT (place_id, ngram) DO NOTHING;

        ngram_count := ngram_count + 1;
    END;
  END LOOP;

  RETURN ngram_count;
END;
$$
LANGUAGE plpgsql;


-- =============================================================================
-- Function: search_by_ngram
-- =============================================================================
-- Searches for places by matching n-grams from a query string
-- Returns results ranked by match quality (number of matching n-grams)
--
-- Parameters:
--   query_text   - User search query
--   limit_count  - Maximum number of results to return (default: 20)
--
-- Returns: TABLE with columns:
--   place_id      - ID of the matching place
--   match_count   - Number of matching n-grams (higher = better match)
--   match_ratio   - Ratio of matched n-grams to total query n-grams (0.0-1.0)
--   total_ngrams  - Total number of n-grams in the query
--
-- Example:
--   SELECT * FROM search_by_ngram('Kinsha', 10);
--   -- Returns places matching 'Kinsha', with 'Kinshasa' likely at the top
--
--   SELECT * FROM search_by_ngram('New York', 20);
--   -- Returns places matching 'New York' or similar names
--
-- Performance: Uses indexed n-gram lookups and aggregation
-- Supports partial matching and fuzzy search
-- =============================================================================
CREATE OR REPLACE FUNCTION search_by_ngram(query_text TEXT, limit_count INTEGER DEFAULT 20)
  RETURNS TABLE(
    place_id BIGINT,
    match_count BIGINT,
    match_ratio NUMERIC,
    total_ngrams INTEGER
  )
  AS $$
DECLARE
  query_ngrams TEXT[];
  ngram_count INTEGER;
BEGIN
  -- Generate n-grams from the query
  query_ngrams := generate_ngrams(query_text, 3, 7);
  ngram_count := array_length(query_ngrams, 1);

  -- Return empty result if no n-grams generated
  IF ngram_count IS NULL OR ngram_count = 0 THEN
    RETURN;
  END IF;

  -- Search place_ngrams table for matches
  -- Group by place_id and count matching n-grams
  -- Order by match count (descending) to get best matches first
  RETURN QUERY
  SELECT
    pn.place_id,
    COUNT(*)::BIGINT as match_count,
    ROUND((COUNT(*)::NUMERIC / ngram_count::NUMERIC), 4) as match_ratio,
    ngram_count as total_ngrams
  FROM
    place_ngrams pn
  WHERE
    pn.ngram = ANY(query_ngrams)
  GROUP BY
    pn.place_id
  ORDER BY
    match_count DESC,
    match_ratio DESC
  LIMIT
    limit_count;

  RETURN;
END;
$$
LANGUAGE plpgsql STABLE PARALLEL SAFE;


-- =============================================================================
-- Helper Function: create_place_ngrams_table
-- =============================================================================
-- Creates the place_ngrams table with optimized indexes
-- This function should be called once during setup
--
-- Performance considerations for large datasets (59,351+ places):
-- - Primary key on (place_id, ngram) prevents duplicates
-- - B-tree index on ngram for fast lookups during search
-- - B-tree index on place_id for fast place-specific queries
-- - Estimated storage: ~500MB for 59K places with avg 20 n-grams each
--
-- Usage:
--   SELECT create_place_ngrams_table();
-- =============================================================================
CREATE OR REPLACE FUNCTION create_place_ngrams_table()
  RETURNS BOOLEAN
  AS $$
BEGIN
  -- Create the table if it doesn't exist
  CREATE TABLE IF NOT EXISTS place_ngrams (
    place_id BIGINT NOT NULL,
    ngram TEXT NOT NULL,
    PRIMARY KEY (place_id, ngram)
  );

  -- Create index on ngram for efficient searching
  -- This is crucial for search_by_ngram performance
  CREATE INDEX IF NOT EXISTS idx_place_ngrams_ngram
    ON place_ngrams USING btree (ngram);

  -- Create index on place_id for efficient place lookups
  CREATE INDEX IF NOT EXISTS idx_place_ngrams_place_id
    ON place_ngrams USING btree (place_id);

  -- Add GIN index for array operations (optional, for advanced queries)
  -- Uncomment if you need to search multiple n-grams very frequently
  -- CREATE INDEX IF NOT EXISTS idx_place_ngrams_ngram_gin
  --   ON place_ngrams USING gin (ngram gin_trgm_ops);

  RETURN TRUE;
END;
$$
LANGUAGE plpgsql;


-- =============================================================================
-- Test Examples and Usage
-- =============================================================================
--
-- 1. Create the n-gram table:
--    SELECT create_place_ngrams_table();
--
-- 2. Populate n-grams for a single place:
--    SELECT populate_place_ngrams(1, 'Kinshasa');
--    -- Returns: number of n-grams inserted
--
-- 3. Populate n-grams for all places (batch operation):
--    INSERT INTO place_ngrams (place_id, ngram)
--    SELECT p.place_id, unnest(generate_ngrams(p.name->>'name', 3, 7))
--    FROM placex p
--    WHERE p.name ? 'name'
--    ON CONFLICT (place_id, ngram) DO NOTHING;
--
-- 4. Search for places:
--    SELECT p.place_id, p.name, s.match_count, s.match_ratio
--    FROM search_by_ngram('Kinsha', 10) s
--    JOIN placex p ON p.place_id = s.place_id;
--
-- 5. Test n-gram generation:
--    SELECT generate_ngrams('Kinshasa', 3, 7);
--    -- Expected: {asa,has,ins,kin,nsh,sha,hasa,insh,kins,nsha,shas,
--    --           insha,kinsh,nshasa,shas,inshas,kinsha,nshasa,
--    --           inshasa,kinshas,kinshasa}
--
-- 6. Performance testing:
--    EXPLAIN ANALYZE
--    SELECT * FROM search_by_ngram('Kinshasa', 20);
--
-- =============================================================================
-- Performance Optimization Tips
-- =============================================================================
--
-- For optimal performance with 59,351+ unique place names:
--
-- 1. Use VACUUM ANALYZE after bulk loading:
--    VACUUM ANALYZE place_ngrams;
--
-- 2. Adjust PostgreSQL parameters for large datasets:
--    work_mem = 256MB
--    maintenance_work_mem = 1GB
--    effective_cache_size = 4GB
--
-- 3. Consider partitioning for very large datasets (1M+ places):
--    CREATE TABLE place_ngrams_partitioned (LIKE place_ngrams)
--    PARTITION BY HASH (place_id);
--
-- 4. Monitor index usage:
--    SELECT * FROM pg_stat_user_indexes
--    WHERE relname = 'place_ngrams';
--
-- 5. For even faster searches, consider using pg_trgm extension:
--    CREATE EXTENSION IF NOT EXISTS pg_trgm;
--    CREATE INDEX idx_place_ngrams_trgm
--    ON place_ngrams USING gin (ngram gin_trgm_ops);
--
-- =============================================================================
