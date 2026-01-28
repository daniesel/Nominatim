-- SPDX-License-Identifier: GPL-2.0-only
--
-- This file is part of Nominatim. (https://nominatim.org)
--
-- Copyright (C) 2026 by the Nominatim developer community.
-- For a full list of authors see the git log.

-- N-gram generation functions for substring search

-- Generate trigrams (3-character n-grams) from a text string
-- Returns an array of unique trigrams
CREATE OR REPLACE FUNCTION generate_ngrams(text_input TEXT, ngram_size INTEGER DEFAULT 3)
RETURNS TEXT[] AS $$
DECLARE
  ngrams TEXT[];
  normalized_text TEXT;
  text_length INTEGER;
  i INTEGER;
  ngram TEXT;
BEGIN
  -- Normalize: lowercase and trim
  normalized_text := lower(trim(text_input));
  text_length := length(normalized_text);

  -- Need at least ngram_size characters
  IF text_length < ngram_size THEN
    RETURN ARRAY[]::TEXT[];
  END IF;

  ngrams := ARRAY[]::TEXT[];

  -- Extract all n-grams
  FOR i IN 1..(text_length - ngram_size + 1) LOOP
    ngram := substring(normalized_text from i for ngram_size);
    -- Only add if not already present (keep unique)
    IF NOT (ngram = ANY(ngrams)) THEN
      ngrams := array_append(ngrams, ngram);
    END IF;
  END LOOP;

  RETURN ngrams;
END;
$$ LANGUAGE plpgsql IMMUTABLE;


-- Generate trigrams from all name variants in an hstore
-- Returns a table with (ngram, name_key) pairs
CREATE OR REPLACE FUNCTION generate_ngrams_from_hstore(names HSTORE, ngram_size INTEGER DEFAULT 3)
RETURNS TABLE(ngram TEXT, name_key TEXT) AS $$
DECLARE
  name_record RECORD;
  ngram_array TEXT[];
  single_ngram TEXT;
BEGIN
  -- Iterate through all key-value pairs in the hstore
  FOR name_record IN SELECT key, value FROM each(names) LOOP
    -- Skip null or empty values
    IF name_record.value IS NULL OR trim(name_record.value) = '' THEN
      CONTINUE;
    END IF;

    -- Generate ngrams for this name variant
    ngram_array := generate_ngrams(name_record.value, ngram_size);

    -- Return each ngram with its source key
    FOREACH single_ngram IN ARRAY ngram_array LOOP
      ngram := single_ngram;
      name_key := name_record.key;
      RETURN NEXT;
    END LOOP;
  END LOOP;

  RETURN;
END;
$$ LANGUAGE plpgsql IMMUTABLE;


-- Populate ngrams for a single place
-- This is useful for triggers or single-place updates
CREATE OR REPLACE FUNCTION populate_place_ngrams(p_place_id BIGINT)
RETURNS INTEGER AS $$
DECLARE
  place_record RECORD;
  ngram_count INTEGER := 0;
BEGIN
  -- Get the place with its names
  SELECT place_id, name INTO place_record
  FROM placex
  WHERE place_id = p_place_id AND name IS NOT NULL;

  IF NOT FOUND THEN
    RETURN 0;
  END IF;

  -- Delete existing ngrams for this place
  DELETE FROM place_ngrams WHERE place_id = p_place_id;

  -- Insert new ngrams
  INSERT INTO place_ngrams (place_id, ngram, name_key)
  SELECT p_place_id, ngram, name_key
  FROM generate_ngrams_from_hstore(place_record.name);

  GET DIAGNOSTICS ngram_count = ROW_COUNT;

  RETURN ngram_count;
END;
$$ LANGUAGE plpgsql;


-- Search for places by substring using n-grams
-- This function demonstrates how to use the n-gram table for searches
CREATE OR REPLACE FUNCTION search_places_by_substring(
  search_term TEXT,
  result_limit INTEGER DEFAULT 50
)
RETURNS TABLE(
  place_id BIGINT,
  name HSTORE,
  class TEXT,
  type TEXT,
  country_code VARCHAR(2),
  rank_search SMALLINT,
  match_count BIGINT
) AS $$
BEGIN
  RETURN QUERY
  WITH matching_ngrams AS (
    -- Find all ngrams that could be in the search term
    SELECT DISTINCT pn.place_id, COUNT(*) as ngram_matches
    FROM place_ngrams pn
    WHERE pn.ngram = ANY(generate_ngrams(search_term))
    GROUP BY pn.place_id
  ),
  ranked_places AS (
    SELECT
      p.place_id,
      p.name,
      p.class,
      p.type,
      p.country_code,
      p.rank_search,
      mn.ngram_matches,
      -- Verify the actual name contains the search term (case-insensitive)
      EXISTS(
        SELECT 1 FROM each(p.name)
        WHERE lower(value) LIKE '%' || lower(search_term) || '%'
      ) as exact_match
    FROM matching_ngrams mn
    JOIN placex p ON p.place_id = mn.place_id
    WHERE mn.ngram_matches >= GREATEST(1, length(search_term) - 2)  -- Fuzzy threshold
  )
  SELECT
    rp.place_id,
    rp.name,
    rp.class,
    rp.type,
    rp.country_code,
    rp.rank_search,
    rp.ngram_matches
  FROM ranked_places rp
  WHERE rp.exact_match  -- Only return places that actually contain the substring
  ORDER BY rp.ngram_matches DESC, rp.rank_search ASC
  LIMIT result_limit;
END;
$$ LANGUAGE plpgsql STABLE;
