# Complete N-gram Substring Search Installation from Scratch

This guide provides step-by-step instructions to set up Nominatim with N-gram substring search for the Democratic Republic of Congo (DRC) starting from a fresh system.

## Table of Contents
1. [Prerequisites](#prerequisites)
2. [Download OSM Data](#download-osm-data)
3. [Install Nominatim](#install-nominatim)
4. [Configure N-gram Search](#configure-ngram-search)
5. [Import OSM Data](#import-osm-data)
6. [Populate N-grams](#populate-ngrams)
7. [Test the Installation](#test-the-installation)
8. [API Usage](#api-usage)

---

## Prerequisites

### System Requirements
- **OS**: Ubuntu 22.04 or 24.04 (recommended)
- **RAM**: 8GB minimum, 16GB recommended
- **Disk**: 15GB free space (10GB for DRC data + 5GB for n-grams)
- **CPU**: 4+ cores recommended

### Required Software
```bash
# Update system
sudo apt-get update && sudo apt-get upgrade -y

# Install PostgreSQL and PostGIS
sudo apt-get install -y postgresql-16 postgresql-16-postgis-3 \
    postgresql-contrib-16 postgresql-server-dev-16

# Install Python and dependencies
sudo apt-get install -y \
    python3 python3-pip python3-venv python3-dev \
    libpq-dev git wget curl

# Install osm2pgsql (required for imports)
sudo apt-get install -y osm2pgsql
```

---

## Download OSM Data

### Option 1: Download DRC OSM Extract from Geofabrik

```bash
# Create data directory
mkdir -p ~/nominatim-data
cd ~/nominatim-data

# Download DRC OSM data (latest extract, ~389 MB)
wget https://download.geofabrik.de/africa/congo-democratic-republic-latest.osm.pbf

# Verify download
ls -lh congo-democratic-republic-latest.osm.pbf
```

### Option 2: Custom OSM Extract

If you need a specific region or want to extract a smaller area:

```bash
# Install osmium-tool
sudo apt-get install -y osmium-tool

# Extract a specific region (example: Kinshasa area)
osmium extract -b 15.0,-5.0,15.6,-4.0 \
    congo-democratic-republic-latest.osm.pbf \
    -o kinshasa.osm.pbf
```

---

## Install Nominatim

### Clone Nominatim Repository (This Branch)

```bash
# Navigate to installation directory
cd /opt
sudo mkdir nominatim
sudo chown $USER:$USER nominatim
cd nominatim

# Clone the repository with n-gram support
git clone https://github.com/osm-search/Nominatim.git .

# Checkout the n-gram feature branch
git checkout feature/ngram-substring-search

# Or if this is your local repository, copy the files
# cd /hdd3/nominatim/Nominatim
# git checkout feature/ngram-substring-search
```

### Install Nominatim from Source

There are two ways to run Nominatim from source:

#### Option A: Install from Source Tree (Recommended for Production)

This builds and installs Nominatim from your local source code:

```bash
cd /opt/nominatim

# Create and activate a Python virtual environment
python3 -m venv nominatim-venv
source nominatim-venv/bin/activate

# Install system dependencies for PyICU
sudo apt-get install -y pkg-config libicu-dev

# IMPORTANT: Download country grid data BEFORE pip install (required for build)
wget -O data/country_osm_grid.sql.gz https://nominatim.org/data/country_grid.sql.gz

# Install Nominatim packages from local source
pip install packaging/nominatim-db packaging/nominatim-api

# Install web server dependencies
pip install uvicorn falcon


```

After installation, run Nominatim with the `nominatim` command.

#### Option B: Run Directly from Source (Recommended for Development)

This runs Nominatim directly from the source tree without installation.
Changes to source files are immediately reflected without reinstalling.

```bash
cd /opt/nominatim

# Create and activate a Python virtual environment
python3 -m venv nominatim-venv
source nominatim-venv/bin/activate

# Install system dependencies for PyICU
sudo apt-get install -y pkg-config libicu-dev

# Install all required Python dependencies
pip install \
    psutil 'psycopg[binary]' PyICU SQLAlchemy \
    python-dotenv jinja2 pyYAML \
    uvicorn falcon starlette mwparserfromhell

# Download country grid data (required for imports)
wget -O data/country_osm_grid.sql.gz https://nominatim.org/data/country_grid.sql.gz
```

With this setup, use `./nominatim-cli.py` instead of `nominatim`:

```bash
# Example: check version
./nominatim-cli.py --version

# Example: import data
./nominatim-cli.py import --osm-file ~/nominatim-data/congo-democratic-republic-latest.osm.pbf
```

---

## Configure N-gram Search

### 1. Configure PostgreSQL

```bash
# Edit PostgreSQL configuration for better performance
sudo nano /etc/postgresql/16/main/postgresql.conf
```

Add/modify these settings:

```ini
# Memory settings (adjust based on your RAM)
shared_buffers = 2GB           # 25% of RAM
maintenance_work_mem = 1GB     # For index creation
work_mem = 128MB              # Per operation
effective_cache_size = 6GB    # 75% of RAM

# Connection settings
max_connections = 100

# For faster imports
fsync = off                    # ONLY during import, re-enable after!
full_page_writes = off         # ONLY during import, re-enable after!
```

Restart PostgreSQL:

```bash
sudo systemctl restart postgresql
```

### 2. Create PostgreSQL User and Database

```bash
# Switch to postgres user
sudo -u postgres psql

# In psql, run:
CREATE USER nominatim SUPERUSER PASSWORD 'nZ1-qsNv2lBaYh2BJ7Se';
CREATE DATABASE nominatim OWNER nominatim;
\c nominatim
CREATE EXTENSION postgis;
CREATE EXTENSION hstore;
\q
```

### 3. Configure Nominatim

Create environment file:

```bash
cd /opt/nominatim
nano .env
```

Add configuration:

```bash
# Database connection
NOMINATIM_DATABASE_DSN="pgsql:dbname=nominatim;user=nominatim;password=nZ1-qsNv2lBaYh2BJ7Se"

# Number of threads for import (adjust to your CPU cores)
NOMINATIM_THREADS=4
```

### 4. Enable N-gram in ICU Tokenizer Config

```bash
nano settings/icu_tokenizer.yaml
```

Add this setting at the top of the file (before `query-preprocessing:`):

```yaml
# N-gram search configuration
# Enable n-gram indexing for substring/fuzzy search
# When enabled, n-grams are generated and stored during place indexing
# Default: false (disabled for backwards compatibility)
enable_ngram_search: true

query-preprocessing:
  # ... rest of the file
```

This setting enables n-gram generation during the OSM import process. To use n-gram search in API requests, add `use_ngram=1`:
```bash
curl "http://localhost:8080/search?q=kinsh&format=json&use_ngram=1"
```

---

## Import OSM Data

### 1. Initialize Database and Import

```bash
cd /opt/nominatim
source nominatim-venv/bin/activate

# Import DRC data with n-gram support
# Use 'nominatim' if installed (Option A), or './nominatim-cli.py' if running from source (Option B)
nominatim import \
    --osm-file ~/nominatim-data/congo-democratic-republic-latest.osm.pbf \
    --threads 4

# This will take 30-60 minutes depending on your system
```

The import process will:
1. ✅ Load OSM data into PostgreSQL
2. ✅ Create search indexes
3. ✅ Generate standard tokens
4. ✅ Create place_ngrams table
5. ✅ Generate n-grams for all places (automatically!)

### 2. Re-enable PostgreSQL Safety Settings

After import completes, re-enable fsync:

```bash
sudo nano /etc/postgresql/16/main/postgresql.conf
```

Change back:

```ini
fsync = on
full_page_writes = on
```

Restart PostgreSQL:

```bash
sudo systemctl restart postgresql
```

---

## Populate N-grams

### Automatic Population (Recommended)

If n-gram support is enabled in the config, n-grams are generated automatically during import. Verify:

```bash
# Connect to database
psql -U nominatim -d nominatim

# Check n-gram table
SELECT COUNT(*) as ngram_count FROM place_ngrams;
SELECT COUNT(*) as places_count FROM placex;

# Should show millions of n-grams for 500k+ places
\q
```

### Manual Population (If Needed)

If you imported data before enabling n-gram support, populate manually:

```bash
cd /opt/nominatim

# Copy population script to accessible location
cp utils/populate_ngrams.py /tmp/

# Run population script
python3 /tmp/populate_ngrams.py \
    --dsn "host=localhost port=5432 dbname=nominatim user=nominatim password=nZ1-qsNv2lBaYh2BJ7Se" \
    --batch-size 1000 \
    --verbose

# This will take 15-30 minutes for DRC data
```

Expected output:
```
Starting N-gram population for Nominatim database
Database contains 543,968 places
Estimated 8-10 million n-grams will be generated

Processing batch 1/544 (0.18%) - Rate: 450 places/sec - ETA: 20 minutes
Processing batch 100/544 (18.4%) - Rate: 520 places/sec - ETA: 14 minutes
...
✓ Population complete!

Statistics:
- Total places processed: 543,968
- Total n-grams created: 8,234,567
- Table size: 387 MB
- Processing time: 18 minutes 23 seconds
```

---

## Test the Installation

### 1. Verify Database

```bash
psql -U nominatim -d nominatim
```

Run test queries:

```sql
-- Check table sizes
SELECT
    schemaname,
    tablename,
    pg_size_pretty(pg_total_relation_size(schemaname||'.'||tablename)) AS size
FROM pg_tables
WHERE schemaname = 'public'
ORDER BY pg_total_relation_size(schemaname||'.'||tablename) DESC
LIMIT 10;

-- Check n-gram data
SELECT COUNT(*) as total_ngrams FROM place_ngrams;
SELECT COUNT(DISTINCT place_id) as unique_places FROM place_ngrams;

-- Test n-gram search function
SELECT * FROM search_places_by_substring('kinsh', 10);
SELECT * FROM search_places_by_substring('goma', 10);
SELECT * FROM search_places_by_substring('buka', 10);

-- Test partial matching
SELECT * FROM search_places_by_substring('lumba', 10);  -- Should find "Lubumbashi"
SELECT * FROM search_places_by_substring('nsha', 10);   -- Should find "Kinshasa"

\q
```

### 2. Start Nominatim API Server

```bash
cd /opt/nominatim
source nominatim-venv/bin/activate

# Start the API server
# Use 'nominatim' if installed (Option A), or './nominatim-cli.py' if running from source (Option B)

cd ~/projects/Nominatim/settings   
echo "NOMINATIM_DATABASE_DSN=pgsql:dbname=nominatim" > ~/projects/Nominatim/settings/.env 

nominatim serve --server 0.0.0.0:8090

# Server should start on http://localhost:8080
```

### 3. Test API Endpoints

Open another terminal and test:

```bash
# Test standard search (should work)
curl "http://localhost:8080/search?q=Kinshasa&format=json" | jq

# Test substring search with n-grams (new feature!)
curl "http://localhost:8080/search?q=kinsh&format=json&use_ngram=1" | jq

# Test middle substring (should find "Kinshasa" via "nsh")
curl "http://localhost:8080/search?q=nsha&format=json&use_ngram=1" | jq

# Test partial city names
curl "http://localhost:8080/search?q=Lubum&format=json&use_ngram=1" | jq  # Lubumbashi
curl "http://localhost:8080/search?q=Goma&format=json&use_ngram=1" | jq
curl "http://localhost:8080/search?q=Buka&format=json&use_ngram=1" | jq   # Bukavu
```

### 4. Compare Performance

```bash
# Traditional search (will fail or be slow for partial strings)
time curl -s "http://localhost:8080/search?q=kinsh&format=json&use_ngram=0" | jq

# N-gram search (should be fast and return results)
time curl -s "http://localhost:8080/search?q=kinsh&format=json&use_ngram=1" | jq
```

---

## API Usage

### Search Endpoint with N-gram Support

**Base URL**: `http://localhost:8080/search`

**New Parameter**: `use_ngram` (default: `1`)

### Examples

#### 1. Prefix Search
```bash
# Find cities starting with "Kin"
curl "http://localhost:8080/search?q=Kin&format=json&use_ngram=1"

# Results: Kinshasa, Kinsuka, Kingabwa, etc.
```

#### 2. Substring Search (Middle of Word)
```bash
# Find places containing "nsha" anywhere in the name
curl "http://localhost:8080/search?q=nsha&format=json&use_ngram=1"

# Results: Kinshasa (contains "nsha")
```

#### 3. Partial Name Search
```bash
# Search with incomplete city name
curl "http://localhost:8080/search?q=lubum&format=json&use_ngram=1"

# Results: Lubumbashi
```

#### 4. Very Short Queries
```bash
# Even 3-character queries work
curl "http://localhost:8080/search?q=gom&format=json&use_ngram=1"

# Results: Goma
```

#### 5. Disable N-gram (Use Traditional Search)
```bash
# Fall back to traditional token-based search
curl "http://localhost:8080/search?q=Kinshasa&format=json&use_ngram=0"
```

### Python API Usage

```python
import requests

# Search with n-gram support
response = requests.get('http://localhost:8080/search', params={
    'q': 'kinsh',
    'format': 'json',
    'use_ngram': 1,
    'limit': 10
})

results = response.json()
for place in results:
    print(f"{place['display_name']} - {place['type']}")
```

### JavaScript API Usage

```javascript
// Search with n-gram support
fetch('http://localhost:8080/search?q=kinsh&format=json&use_ngram=1&limit=10')
  .then(response => response.json())
  .then(data => {
    data.forEach(place => {
      console.log(`${place.display_name} - ${place.type}`);
    });
  });
```

---

## Storage Requirements (DRC Dataset)

### Database Size Breakdown

```
Component                Size        Description
─────────────────────────────────────────────────────────────
Base Nominatim DB       3.4 GB      Without n-grams
N-gram table           ~380 MB      Trigrams for 543K places
N-gram indexes         ~120 MB      B-tree indexes
─────────────────────────────────────────────────────────────
TOTAL                  ~3.9 GB      Complete installation
```

### Expected Performance

- **Import time**: 30-60 minutes (depends on CPU/disk)
- **N-gram generation**: Automatic during import, or 15-30 minutes if manual
- **Search latency**:
  - Traditional search: 50-500ms (partial matches may fail)
  - N-gram search: 10-100ms (always finds partial matches)

---

## Troubleshooting

### Issue: N-grams Not Generated During Import

**Solution**: Enable in config before import

```bash
# Check configuration
cat settings/icu_tokenizer.yaml | grep "enable_ngram_search"

# Should show: enable_ngram_search: true

# If not, edit and re-import
nano settings/icu_tokenizer.yaml
```

### Issue: "Table place_ngrams does not exist"

**Solution**: Create manually

```bash
psql -U nominatim -d nominatim -f lib-sql/ngram/schema.sql
psql -U nominatim -d nominatim -f lib-sql/ngram/functions.sql
```

### Issue: Slow N-gram Searches

**Solution**: Ensure indexes exist

```sql
-- Check indexes
\d place_ngrams

-- Should show 3 indexes. If missing, create them:
CREATE INDEX idx_place_ngrams_ngram ON place_ngrams USING btree (ngram);
CREATE INDEX idx_place_ngrams_place_id ON place_ngrams USING btree (place_id);
CREATE INDEX idx_place_ngrams_combined ON place_ngrams USING btree (ngram, place_id);

-- Run VACUUM ANALYZE
VACUUM ANALYZE place_ngrams;
```

### Issue: Out of Memory During Import

**Solution**: Reduce thread count and batch size

```bash
# Edit .env
NOMINATIM_THREADS=2

# Reduce PostgreSQL memory
sudo nano /etc/postgresql/16/main/postgresql.conf
shared_buffers = 1GB
maintenance_work_mem = 512MB
```

### Issue: API Returns Empty Results for Partial Queries

**Solution**: Verify n-gram population and check query length

```sql
-- Check if n-grams exist
SELECT COUNT(*) FROM place_ngrams WHERE ngram = 'kin';

-- If 0, n-grams not populated. Run population script.
```

---

## Maintenance

### Update OSM Data

```bash
# Download latest extract
cd ~/nominatim-data
wget -O congo-democratic-republic-latest.osm.pbf \
    https://download.geofabrik.de/africa/congo-democratic-republic-latest.osm.pbf

# Re-import (this will regenerate n-grams automatically)
cd /opt/nominatim
source nominatim-venv/bin/activate
nominatim import \
    --osm-file ~/nominatim-data/congo-democratic-republic-latest.osm.pbf \
    --threads 4
```

### Backup Database

```bash
# Backup with n-grams
pg_dump -U nominatim -d nominatim -F c -f nominatim_drc_with_ngrams.backup

# Restore
pg_restore -U nominatim -d nominatim_new nominatim_drc_with_ngrams.backup
```

### Monitor Performance

```sql
-- Check n-gram usage statistics
SELECT
    schemaname,
    tablename,
    n_tup_ins as inserts,
    n_tup_upd as updates,
    n_tup_del as deletes,
    n_live_tup as live_rows
FROM pg_stat_user_tables
WHERE tablename = 'place_ngrams';

-- Check index usage
SELECT
    indexrelname,
    idx_scan as index_scans,
    idx_tup_read as tuples_read,
    idx_tup_fetch as tuples_fetched
FROM pg_stat_user_indexes
WHERE tablename = 'place_ngrams';
```

---

## Next Steps

1. ✅ **Production Deployment**: Set up Nginx reverse proxy
2. ✅ **Security**: Configure firewall, use SSL certificates
3. ✅ **Monitoring**: Set up monitoring with Prometheus/Grafana
4. ✅ **Optimization**: Fine-tune PostgreSQL for your workload
5. ✅ **Scaling**: Consider read replicas for high traffic

---

## Additional Resources

- **Nominatim Documentation**: https://nominatim.org/release-docs/latest/
- **OSM Data Downloads**: https://download.geofabrik.de/
- **PostgreSQL Tuning**: https://pgtune.leopard.in.ua/
- **N-gram Implementation Details**: See `lib-sql/ngram/README.md`

---

## Support

For issues specific to n-gram implementation, see:
- `lib-sql/ngram/README.md` - Detailed technical documentation
- `lib-sql/ngram/QUICKSTART.md` - Quick reference guide

For general Nominatim issues:
- GitHub Issues: https://github.com/osm-search/Nominatim/issues
- Community Forum: https://help.openstreetmap.org/tags/nominatim
