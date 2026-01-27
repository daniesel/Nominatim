# N-gram Search - Usage Example

## Enabling N-gram Search

### Step 1: Configure the Tokenizer

Edit `settings/icu_tokenizer.yaml` and change:

```yaml
enable_ngram_search: false
```

to:

```yaml
enable_ngram_search: true
```

### Step 2: Initialize or Update Database

For a **new database**:
```bash
nominatim import --osm-file your-data.osm.pbf
```

For an **existing database** (re-initialize tokenizer):
```bash
nominatim refresh --functions
```

This will:
1. Create the `place_ngrams` table with proper indexes
2. Load the n-gram SQL functions
3. Enable n-gram population during indexing

### Step 3: Import or Update Places

When places are indexed, n-grams will be automatically generated:

```bash
# Import new data
nominatim import --osm-file new-data.osm.pbf

# Or update existing places
nominatim index
```

## Verifying N-gram Population

### Check Table Existence

```sql
-- Check if table exists
SELECT EXISTS (
    SELECT FROM pg_tables
    WHERE tablename = 'place_ngrams'
);
```

### Check N-gram Count

```sql
-- Count total n-grams
SELECT COUNT(*) FROM place_ngrams;

-- Count n-grams per place
SELECT place_id, place_name, COUNT(*) as ngram_count
FROM place_ngrams
GROUP BY place_id, place_name
ORDER BY ngram_count DESC
LIMIT 10;
```

### Inspect N-grams for a Specific Place

```sql
-- View n-grams for "Kinshasa"
SELECT ngram, ngram_length, position
FROM place_ngrams
WHERE place_name = 'Kinshasa'
ORDER BY ngram_length, position;
```

Expected output:
```
  ngram  | ngram_length | position
---------+--------------+----------
 kin     |            3 |        0
 ins     |            3 |        1
 nsh     |            3 |        2
 sha     |            3 |        3
 has     |            3 |        4
 asa     |            3 |        5
 kins    |            4 |        0
 insh    |            4 |        1
 ...
```

## Using N-gram Search

### Test SQL Function

```sql
-- Search for places matching "kinsh"
SELECT p.place_id, p.name, s.match_count, s.match_ratio
FROM search_by_ngram('kinsh', 10) s
JOIN placex p ON p.place_id = s.place_id;
```

### Direct N-gram Query

```sql
-- Find places with n-grams matching "sha"
SELECT DISTINCT place_id, place_name
FROM place_ngrams
WHERE ngram = 'sha'
ORDER BY place_name
LIMIT 20;
```

### Fuzzy/Substring Search

```sql
-- Find places with partial match
SELECT place_name, COUNT(*) as matches
FROM place_ngrams
WHERE ngram IN (
    SELECT unnest(generate_ngrams('kinsha', 3, 7))
)
GROUP BY place_name, place_id
HAVING COUNT(*) >= 3  -- At least 3 n-grams match
ORDER BY matches DESC
LIMIT 10;
```

## Performance Monitoring

### Index Usage

```sql
-- Check index usage
SELECT
    schemaname,
    tablename,
    indexname,
    idx_scan as index_scans,
    idx_tup_read as tuples_read,
    idx_tup_fetch as tuples_fetched
FROM pg_stat_user_indexes
WHERE tablename = 'place_ngrams';
```

### Table Size

```sql
-- Check table and index sizes
SELECT
    pg_size_pretty(pg_relation_size('place_ngrams')) as table_size,
    pg_size_pretty(pg_total_relation_size('place_ngrams')) as total_size;
```

### Query Performance

```sql
-- Test query performance
EXPLAIN ANALYZE
SELECT * FROM search_by_ngram('kinshasa', 20);
```

## Maintenance

### Rebuild N-grams for All Places

```sql
-- Clear existing n-grams
TRUNCATE place_ngrams;

-- Repopulate from placex
INSERT INTO place_ngrams (ngram, place_id, place_name, rank, ngram_length, position)
SELECT
    ngram,
    p.place_id,
    p.name->>'name',
    30,
    length(ngram),
    0
FROM placex p,
     LATERAL generate_ngrams(p.name->>'name', 3, 7) as ngram
WHERE p.name ? 'name'
ON CONFLICT DO NOTHING;

-- Vacuum and analyze
VACUUM ANALYZE place_ngrams;
```

### Update N-grams for Specific Place

```sql
-- Delete old n-grams
DELETE FROM place_ngrams WHERE place_id = 12345;

-- Regenerate n-grams
SELECT populate_place_ngrams(12345, 'New Place Name');
```

### Disable N-gram Search

To disable n-gram search:

1. Edit `settings/icu_tokenizer.yaml`:
   ```yaml
   enable_ngram_search: false
   ```

2. Optionally drop the table to free space:
   ```sql
   DROP TABLE IF EXISTS place_ngrams CASCADE;
   ```

## Integration with Nominatim API

The n-gram search can be used in the Nominatim API search endpoint:

```python
# In your search implementation
from nominatim_api.search.db_searches.ngram_search import NgramSearch

# Create n-gram search
ngram_search = NgramSearch(penalty=0.5, query_text="kinsh")

# Execute search
results = await ngram_search.lookup(conn, search_details)
```

## Troubleshooting

### N-grams Not Being Generated

Check if:
1. `enable_ngram_search` is set to `true` in config
2. Tables and functions were created: `SELECT * FROM place_ngrams LIMIT 1;`
3. Places have a place_id: `SELECT COUNT(*) FROM placex WHERE place_id IS NOT NULL;`
4. Check logs for errors during indexing

### Slow Indexing

If indexing becomes slow:
1. Monitor n-gram generation: Check query time for `populate_place_ngrams()`
2. Adjust PostgreSQL work_mem: `SET work_mem = '256MB';`
3. Consider disabling n-grams for initial import, then batch populate

### High Storage Usage

To reduce storage:
1. Adjust n-gram size range (e.g., only 3-5 instead of 3-7)
2. Modify `generate_ngrams()` to use smaller range
3. Add filters to skip very short or very long names

## Example: Complete Workflow

```bash
# 1. Configure
echo "enable_ngram_search: true" >> settings/icu_tokenizer.yaml

# 2. Initialize database
nominatim import --osm-file country-data.osm.pbf

# 3. Verify n-gram population
psql nominatim -c "SELECT COUNT(*) FROM place_ngrams;"

# 4. Test search
psql nominatim -c "SELECT * FROM search_by_ngram('kinsha', 5);"

# 5. Check performance
psql nominatim -c "EXPLAIN ANALYZE SELECT * FROM search_by_ngram('test', 10);"
```

## Notes

- N-gram generation adds 5-10% overhead to indexing time
- Search performance is optimized with B-tree and GIN indexes
- Only the first valid name (name, official_name, ref) is indexed
- N-grams are lowercase and stripped of special characters
- Position 0 indicates a prefix match (higher priority in ranking)
