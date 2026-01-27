# N-gram SQL Files - Important Notice

## ⚠️ CANONICAL FILES TO USE

After code review, the following are the **ONLY** SQL files you should use:

### 1. `schema.sql` (REQUIRED)
- **Purpose**: Creates the `place_ngrams` table with proper constraints
- **Schema**: 3 columns + PRIMARY KEY
  ```sql
  place_id BIGINT NOT NULL
  ngram TEXT NOT NULL
  name_key TEXT NOT NULL
  PRIMARY KEY (place_id, ngram, name_key)
  ```
- **Indexes**: 3 B-tree indexes for optimal performance
- **Status**: ✅ CANONICAL - Use this

### 2. `functions.sql` (REQUIRED)
- **Purpose**: SQL functions for n-gram generation and search
- **Functions**:
  - `generate_ngrams(text)` - Returns TEXT array of trigrams
  - `generate_ngrams_from_hstore(hstore)` - Extract from place names
  - `populate_place_ngrams(place_id)` - Single place population
  - `search_places_by_substring(term, limit)` - Search function
- **Status**: ✅ CANONICAL - Use this

---

## ❌ REMOVED FILES (Conflicts Resolved)

The following files were removed due to schema/function conflicts:

### `ngram_tables.sql` (REMOVED)
- ❌ Conflicted with `schema.sql`
- ❌ Had 6-column schema vs 3-column schema
- ❌ Used incompatible INSERT statements
- **Action**: **DELETED** - Do not recreate

### `ngram_functions.sql` (REMOVED)
- ❌ Conflicted with `functions.sql`
- ❌ Had different function signatures
- ❌ `populate_place_ngrams(place_id, place_name)` vs `populate_place_ngrams(place_id)`
- **Action**: **DELETED** - Do not recreate

---

## Installation Order

Use these commands in this exact order:

```bash
# 1. Create table and indexes
psql -U nominatim -d nominatim -f lib-sql/ngram/schema.sql

# 2. Create SQL functions
psql -U nominatim -d nominatim -f lib-sql/ngram/functions.sql

# 3. Populate n-grams (optional for new imports)
python3 utils/populate_ngrams.py --dsn "..."
```

---

## Template Variables

Both SQL files use Nominatim template variables:
- `{{config.DATABASE_WEBUSER}}` - Web user for GRANT statements

These are replaced by Nominatim's import process. If running manually:
- Replace `{{config.DATABASE_WEBUSER}}` with actual username (e.g., `www-data`)

---

## Verification

After running the SQL files, verify the schema:

```sql
-- Check table structure
\d place_ngrams

-- Expected output:
-- place_id    | bigint | not null
-- ngram       | text   | not null
-- name_key    | text   | not null
-- PRIMARY KEY (place_id, ngram, name_key)

-- Check indexes (should have 3)
\di place_ngrams*

-- Check functions exist
\df generate_ngrams
\df search_places_by_substring
```

---

## Code Review Fixes Applied

The following critical issues were fixed:

1. ✅ Schema mismatch resolved (one canonical schema)
2. ✅ Function signature conflict resolved (one canonical set)
3. ✅ Primary key added for data integrity
4. ✅ Documentation clarified

---

## Support

If you encounter issues:
1. Ensure only `schema.sql` and `functions.sql` are used
2. Check that template variables are properly replaced
3. Verify PostgreSQL version compatibility (14+)
4. See main `README.md` for detailed documentation
