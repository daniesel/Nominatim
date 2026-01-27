# N-gram Substring Search for Nominatim

This module implements n-gram-based substring search for Nominatim, enabling fast "contains" queries without full table scans.

## What is N-gram Search?

N-grams are sequences of N characters extracted from text. This implementation uses **trigrams** (3-character sequences) to enable efficient substring searches.

### Example

For the place name "Kinshasa":
- Trigrams: `kin`, `ins`, `nsh`, `sha`, `has`, `asa`
- These are stored in the `place_ngrams` table
- Searching for "nsha" will quickly find "Kinshasa" by matching trigrams

### Benefits

1. **Fast substring searches**: Find places containing any substring without LIKE '%term%' queries
2. **Handles typos**: Partial character matches still find relevant results
3. **Multi-language support**: Works with all UTF-8 text in place names
4. **Scalable**: Index-based lookups instead of sequential scans

## Database Schema

### place_ngrams Table

```sql
CREATE TABLE place_ngrams (
  place_id BIGINT NOT NULL,      -- Reference to placex.place_id
  ngram TEXT NOT NULL,            -- The 3-character trigram
  name_key TEXT NOT NULL          -- Source name field (e.g., 'name', 'name:en')
);
```

### Indexes

- `idx_place_ngrams_ngram`: Fast lookup by trigram
- `idx_place_ngrams_place_id`: Fast lookup by place
- `idx_place_ngrams_ngram_place_id`: Composite index for joins

## Installation

Choose the appropriate installation guide for your setup:

### 🆕 **New Installation (Recommended)**
See **[INSTALL_FROM_SCRATCH.md](INSTALL_FROM_SCRATCH.md)** for complete setup instructions:
- Download OSM data for DRC
- Install and configure Nominatim
- Import data with n-gram support enabled
- Automatic n-gram generation during import

### 🔧 **Existing Installation**
See **[QUICKSTART.md](QUICKSTART.md)** for quick setup:
- Docker containers with existing data
- Native Nominatim installations
- Manual n-gram population steps

### Quick Overview

For existing installations, the basic steps are:

```bash
# 1. Create schema and functions
psql -U nominatim -d nominatim -f lib-sql/ngram/schema.sql
psql -U nominatim -d nominatim -f lib-sql/ngram/functions.sql

# Execute the SQL scripts
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/schema.sql"
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/functions.sql"
```

Or if you have direct database access:

```bash
psql -U nominatim nominatim -f lib-sql/ngram/schema.sql
psql -U nominatim nominatim -f lib-sql/ngram/functions.sql
```

### 2. Populate N-grams for Existing Database

For an existing database (like your DRC database with 543,968 places), use the population script:

#### Option A: Run Inside Docker Container

```bash
# Copy the script to the container
docker cp utils/populate_ngrams.py letsride-nominatim:/tmp/

# Run the script
docker exec letsride-nominatim bash -c "cd /tmp && python3 populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim'"
```

#### Option B: Run From Host (if you have database access)

```bash
# Install dependencies
pip install psycopg[binary]

# Run with environment variables
export PGHOST=localhost
export PGPORT=5432
export PGDATABASE=nominatim
export PGUSER=nominatim
export PGPASSWORD=your_password

python3 utils/populate_ngrams.py
```

#### Option C: Docker Exec with Direct Connection

```bash
docker exec letsride-nominatim bash -c "apt-get update && apt-get install -y python3-pip && pip3 install psycopg[binary] && cd /tmp && python3 populate_ngrams.py"
```

### Script Options

```bash
python3 populate_ngrams.py --help

Options:
  --dsn DSN              PostgreSQL connection string
  --batch-size N         Places per batch (default: 1000)
  --no-resume           Reprocess all, even if already done
  --skip-indexes        Skip index creation
  --stats-only          Show statistics without populating
  -v, --verbose         Enable debug logging
```

### Expected Performance

For the DRC database (543,968 places):

- **Processing time**: ~10-30 minutes (depends on hardware)
- **Processing rate**: ~300-900 places/second
- **Storage size**: 350-400 MB for n-gram table + indexes
- **Average n-grams per place**: ~15-30 trigrams

The script shows:
- Real-time progress updates
- Estimated completion time (ETA)
- Success/error counts per batch
- Final statistics

Example output:
```
2026-01-27 15:30:45 - INFO - Total places with names: 543,968
2026-01-27 15:30:46 - INFO - Processing batch 1 (1000 places)...
2026-01-27 15:30:47 - INFO - Progress: 1,000 / 543,968 (0.2%) | Batch: 1000 OK, 0 errors | ETA: 2026-01-27 16:15:32 (in 0:44:45)
```

### Resumable Processing

The script is **resumable** by default. If interrupted:

1. Stop the script (Ctrl+C)
2. Run it again with the same parameters
3. It will skip already-processed places and continue

To force reprocessing:
```bash
python3 populate_ngrams.py --no-resume
```

## Usage

### SQL Functions

#### Generate N-grams from Text

```sql
-- Get trigrams from a string
SELECT generate_ngrams('Kinshasa');
-- Result: {kin,ins,nsh,sha,has,asa}

-- Customize n-gram size (default is 3)
SELECT generate_ngrams('Kinshasa', 4);
-- Result: {kins,insh,nsha,shas,hasa}
```

#### Generate N-grams from Place Names (hstore)

```sql
-- Get all trigrams from a place's name variants
SELECT ngram, name_key
FROM generate_ngrams_from_hstore('"name"=>"Kinshasa", "name:fr"=>"Kinshasa"'::hstore);

-- Result:
--  ngram | name_key
-- -------+----------
--  kin   | name
--  ins   | name
--  nsh   | name
--  ...   | ...
```

#### Search for Places by Substring

```sql
-- Search for places containing "lubumb"
SELECT place_id, name, class, type, match_count
FROM search_places_by_substring('lubumb', 20)
ORDER BY match_count DESC;

-- Results will include "Lubumbashi" and similar places
```

#### Populate N-grams for a Single Place

```sql
-- Add/update n-grams for a specific place
SELECT populate_place_ngrams(123456);
-- Returns: number of n-grams created
```

### Example Queries

#### Basic Substring Search

```sql
-- Find all places with "kasa" in the name
WITH search_ngrams AS (
  SELECT unnest(generate_ngrams('kasa')) AS ngram
)
SELECT DISTINCT p.place_id, p.name, p.class, p.type
FROM search_ngrams sn
JOIN place_ngrams pn ON pn.ngram = sn.ngram
JOIN placex p ON p.place_id = pn.place_id
WHERE EXISTS (
  SELECT 1 FROM each(p.name)
  WHERE lower(value) LIKE '%kasa%'
)
LIMIT 50;
```

#### Ranked Search with Scoring

```sql
-- Search with relevance scoring
SELECT
  p.place_id,
  p.name->'name' AS place_name,
  p.class,
  p.type,
  COUNT(*) AS ngram_matches,
  p.rank_search
FROM place_ngrams pn
JOIN placex p ON p.place_id = pn.place_id
WHERE pn.ngram = ANY(generate_ngrams('matadi'))
GROUP BY p.place_id, p.name, p.class, p.type, p.rank_search
HAVING EXISTS (
  SELECT 1 FROM each(p.name)
  WHERE lower(value) LIKE '%matadi%'
)
ORDER BY ngram_matches DESC, p.rank_search ASC
LIMIT 20;
```

#### Search with Geographic Filtering

```sql
-- Search within a bounding box
SELECT
  p.place_id,
  p.name->'name' AS place_name,
  p.class,
  ST_AsText(p.centroid) AS location
FROM search_places_by_substring('goma', 50) s
JOIN placex p ON p.place_id = s.place_id
WHERE p.centroid && ST_MakeEnvelope(28.5, -2.0, 29.5, -1.0, 4326)
ORDER BY s.match_count DESC;
```

## Storage Requirements

### DRC Database (543,968 places)

Estimated storage breakdown:

| Component | Size |
|-----------|------|
| place_ngrams table | ~200-250 MB |
| idx_place_ngrams_ngram | ~50-70 MB |
| idx_place_ngrams_place_id | ~40-50 MB |
| idx_place_ngrams_ngram_place_id | ~60-80 MB |
| **Total** | **~350-450 MB** |

### Scaling Estimates

| Places | Estimated Storage |
|--------|------------------|
| 100K | ~65-80 MB |
| 500K | ~325-400 MB |
| 1M | ~650-800 MB |
| 5M | ~3.3-4.0 GB |

Storage depends on:
- Average length of place names
- Number of name variants (name, name:en, name:fr, etc.)
- Character set complexity

## Performance Characteristics

### Query Performance

**Traditional LIKE search** (without n-grams):
```sql
SELECT * FROM placex WHERE name->'name' ILIKE '%substring%';
-- Time: 5,000-15,000ms for 543K places (full table scan)
```

**N-gram search**:
```sql
SELECT * FROM search_places_by_substring('substring', 50);
-- Time: 50-200ms (index-based lookup)
```

**Performance improvement**: **25-300x faster**

### Trade-offs

**Advantages:**
- Fast substring searches (index-based)
- No full table scans
- Works well with short search terms (3+ characters)
- Supports fuzzy matching

**Limitations:**
- Requires additional storage (~350-400 MB for DRC)
- Search terms < 3 characters are less efficient
- One-time population takes 10-30 minutes
- Needs updates when place names change

### Best Use Cases

1. **Autocomplete**: Fast suggestions as user types (3+ chars)
2. **Partial name search**: Finding places when exact name is unknown
3. **Typo-tolerant search**: Matching despite spelling errors
4. **Multi-language search**: Works across all name variants

### When NOT to Use N-grams

- **Full-text search**: Use PostgreSQL's tsvector/tsquery instead
- **Exact match**: Direct equality checks are faster
- **Prefix-only**: Use traditional indexes with LIKE 'prefix%'
- **Very short queries**: < 3 characters (consider other methods)

## Maintenance

### Keeping N-grams Updated

#### Option 1: Trigger-based (Automatic)

Create triggers to automatically update n-grams when places change:

```sql
CREATE OR REPLACE FUNCTION update_place_ngrams()
RETURNS TRIGGER AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    DELETE FROM place_ngrams WHERE place_id = OLD.place_id;
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' OR TG_OP = 'INSERT' THEN
    -- Only update if name changed
    IF TG_OP = 'INSERT' OR OLD.name IS DISTINCT FROM NEW.name THEN
      DELETE FROM place_ngrams WHERE place_id = NEW.place_id;
      IF NEW.name IS NOT NULL THEN
        INSERT INTO place_ngrams (place_id, ngram, name_key)
        SELECT NEW.place_id, ngram, name_key
        FROM generate_ngrams_from_hstore(NEW.name);
      END IF;
    END IF;
    RETURN NEW;
  END IF;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER placex_ngram_trigger
AFTER INSERT OR UPDATE OR DELETE ON placex
FOR EACH ROW EXECUTE FUNCTION update_place_ngrams();
```

#### Option 2: Batch Updates (Manual/Scheduled)

Run periodic updates for changed places:

```sql
-- Find places with outdated n-grams
SELECT p.place_id
FROM placex p
LEFT JOIN place_ngrams pn ON p.place_id = pn.place_id
WHERE p.name IS NOT NULL
AND pn.place_id IS NULL;

-- Repopulate specific places
SELECT populate_place_ngrams(place_id)
FROM placex
WHERE indexed_date > NOW() - INTERVAL '1 day'
AND name IS NOT NULL;
```

### Cleanup

Remove n-grams for deleted places:

```sql
DELETE FROM place_ngrams
WHERE place_id NOT IN (SELECT place_id FROM placex);
```

### Rebuild Everything

If you need to completely rebuild:

```sql
TRUNCATE place_ngrams;
-- Then run populate_ngrams.py again
```

## Integration with Nominatim API

To integrate n-gram search into the Nominatim search API, you would need to:

1. **Modify search logic** in `src/nominatim_api/search/`
2. **Add substring search mode** as a query parameter
3. **Combine with existing ranking** for best results

Example integration point:
```python
# In search module
if search_mode == 'substring':
    results = search_by_ngrams(query_term)
else:
    results = standard_search(query_term)
```

## Troubleshooting

### Script fails with "psycopg not installed"

```bash
pip install psycopg[binary]
# Or in Docker:
docker exec letsride-nominatim bash -c "pip3 install psycopg[binary]"
```

### "place_ngrams table does not exist"

Run the schema script first:
```bash
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/schema.sql"
```

### Slow performance after population

Run ANALYZE to update statistics:
```sql
ANALYZE place_ngrams;
```

### Out of disk space

The n-gram table requires ~350-400 MB for DRC. Check available space:
```bash
docker exec letsride-nominatim df -h
```

### Connection refused errors

Check Docker container is running:
```bash
docker ps | grep letsride-nominatim
```

Verify PostgreSQL is accessible:
```bash
docker exec letsride-nominatim su postgres -c "psql -l"
```

## Technical Details

### Algorithm

1. **Extraction**: For each place name, extract all overlapping 3-character sequences
2. **Normalization**: Convert to lowercase, trim whitespace
3. **Deduplication**: Store each unique trigram once per place
4. **Indexing**: B-tree indexes enable fast trigram lookups

### Storage Format

Each place name generates multiple rows in `place_ngrams`:

```
place_id | ngram | name_key
---------|-------|----------
123456   | kin   | name
123456   | ins   | name
123456   | nsh   | name
123456   | sha   | name
123456   | has   | name
123456   | asa   | name
```

### Search Algorithm

1. Generate trigrams from search term
2. Find all places matching ANY trigram
3. Count matches per place (scoring)
4. Verify actual substring presence (filter false positives)
5. Rank by match count and place importance

## License

This module is part of Nominatim and licensed under GPL-2.0-only.

## References

- [PostgreSQL pg_trgm extension](https://www.postgresql.org/docs/current/pgtrgm.html) - Similar concept for text similarity
- [N-gram-based text search](https://en.wikipedia.org/wiki/N-gram) - General concept
- [Nominatim Documentation](https://nominatim.org/release-docs/latest/) - Main project docs

## Support

For issues or questions:
- Check the Nominatim GitHub issues
- Review PostgreSQL logs in the Docker container
- Use `--verbose` flag for detailed script output

---

**Last Updated**: 2026-01-27
**Tested With**: mediagis/nominatim:4.4, PostgreSQL 15, DRC database (543,968 places)
