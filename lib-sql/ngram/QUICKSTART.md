# N-gram Population Quick Start Guide

Quick instructions to populate n-grams for your existing DRC database.

## Prerequisites

- Docker container running: `letsride-nominatim`
- Database with 543,968 places
- ~400 MB free disk space

## Step-by-Step Instructions

### 1. Copy Files to Docker Container

```bash
# From your Nominatim directory
docker cp lib-sql/ngram/schema.sql letsride-nominatim:/tmp/
docker cp lib-sql/ngram/functions.sql letsride-nominatim:/tmp/
docker cp utils/populate_ngrams.py letsride-nominatim:/tmp/
```

### 2. Install Python Dependencies

```bash
docker exec letsride-nominatim bash -c "pip3 install psycopg[binary]"
```

### 3. Create Database Schema

```bash
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/schema.sql"
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/functions.sql"
```

### 4. Run Population Script

```bash
docker exec letsride-nominatim bash -c "python3 /tmp/populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim'"
```

This will:
- Process all 543,968 places in batches of 1000
- Take approximately 15-30 minutes
- Show progress with ETA
- Create indexes automatically
- Display final statistics

### 5. Verify Success

```bash
docker exec letsride-nominatim su postgres -c "psql nominatim -c 'SELECT COUNT(*) FROM place_ngrams;'"
```

Expected: Several million n-gram entries.

## Test the Search

```bash
docker exec letsride-nominatim su postgres -c "psql nominatim -c \"SELECT * FROM search_places_by_substring('kinshasa', 5);\""
```

## All-in-One Command

Run everything in sequence:

```bash
# Copy files
docker cp lib-sql/ngram/schema.sql letsride-nominatim:/tmp/ && \
docker cp lib-sql/ngram/functions.sql letsride-nominatim:/tmp/ && \
docker cp utils/populate_ngrams.py letsride-nominatim:/tmp/

# Install and run
docker exec letsride-nominatim bash -c "
  pip3 install -q psycopg[binary] && \
  su postgres -c 'psql nominatim -f /tmp/schema.sql' && \
  su postgres -c 'psql nominatim -f /tmp/functions.sql' && \
  python3 /tmp/populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim'
"
```

## Expected Output

```
2026-01-27 15:30:45 - INFO - Successfully connected to database
2026-01-27 15:30:45 - INFO - Schema check passed: place_ngrams table and functions exist
2026-01-27 15:30:45 - INFO - Total places with names: 543,968
2026-01-27 15:30:46 - INFO - Processing batch 1 (1000 places)...
2026-01-27 15:30:47 - INFO - Progress: 1,000 / 543,968 (0.2%) | Batch: 1000 OK, 0 errors | ETA: 2026-01-27 16:15:32
...
2026-01-27 16:00:45 - INFO - N-gram population completed!
2026-01-27 16:00:45 - INFO - Total places processed: 543,968
2026-01-27 16:00:45 - INFO - Total time: 0:30:00
2026-01-27 16:00:45 - INFO - N-gram Statistics:
2026-01-27 16:00:45 - INFO -   Total n-grams: 8,500,000
2026-01-27 16:00:45 - INFO -   Unique n-grams: 45,000
2026-01-27 16:00:45 - INFO -   Places with n-grams: 543,968
2026-01-27 16:00:45 - INFO -   Table size: 385 MB
```

## Troubleshooting

### Permission Denied
If you get "permission denied", ensure scripts are executable:
```bash
chmod +x utils/populate_ngrams.py
```

### psycopg Not Found
Install inside container:
```bash
docker exec letsride-nominatim bash -c "pip3 install psycopg[binary]"
```

### Connection Refused
Check PostgreSQL is running:
```bash
docker exec letsride-nominatim su postgres -c "psql -l"
```

### Out of Space
Check available disk space:
```bash
docker exec letsride-nominatim df -h
```
You need at least 400 MB free.

## Resume After Interruption

If the script is interrupted (Ctrl+C), simply re-run the same command.
It will automatically skip already-processed places:

```bash
docker exec letsride-nominatim bash -c "python3 /tmp/populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim'"
```

## View Statistics Only

```bash
docker exec letsride-nominatim bash -c "python3 /tmp/populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim' --stats-only"
```

## Force Reprocess All

```bash
docker exec letsride-nominatim bash -c "python3 /tmp/populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim' --no-resume"
```

## Next Steps

See the full [README.md](README.md) for:
- Advanced query examples
- API integration
- Maintenance procedures
- Performance tuning

---

For detailed documentation, see [README.md](README.md)
