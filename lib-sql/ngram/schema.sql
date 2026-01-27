-- SPDX-License-Identifier: GPL-2.0-only
--
-- This file is part of Nominatim. (https://nominatim.org)
--
-- Copyright (C) 2026 by the Nominatim developer community.
-- For a full list of authors see the git log.

-- N-gram table for substring search
-- This table stores trigrams (3-character sequences) extracted from place names
-- to enable fast substring searches without full table scans.

DROP TABLE IF EXISTS place_ngrams CASCADE;
CREATE TABLE place_ngrams (
  place_id BIGINT NOT NULL,
  ngram TEXT NOT NULL,
  name_key TEXT NOT NULL,  -- which name variant this ngram comes from (e.g., 'name', 'name:en')
  PRIMARY KEY (place_id, ngram, name_key)  -- Prevent duplicate n-grams for same place
);

-- Index for searching by ngram
CREATE INDEX idx_place_ngrams_ngram ON place_ngrams USING btree (ngram);

-- Index for looking up ngrams by place_id (useful for updates)
CREATE INDEX idx_place_ngrams_place_id ON place_ngrams USING btree (place_id);

-- Composite index for efficient joins
CREATE INDEX idx_place_ngrams_ngram_place_id ON place_ngrams USING btree (ngram, place_id);

GRANT SELECT ON place_ngrams TO "{{config.DATABASE_WEBUSER}}";
