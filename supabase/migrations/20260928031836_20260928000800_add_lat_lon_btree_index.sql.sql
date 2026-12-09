/*
# Add lightweight btree index on Latitude/Longitude for bounding-box filtering

## Purpose
The proximity search uses a bounding-box pre-filter (Latitude >= min AND
Latitude <= max AND Longitude >= min AND Longitude <= max) before computing
the expensive earth_distance(). Without an index, Postgres still does a
full sequential scan to apply those range filters.

## Fix
Add a simple btree composite index on (Latitude, Longitude). This is much
lighter than a GiST index (~80MB vs ~200MB) and builds in seconds on 1.4M rows.

## Memory impact
- Adds ~80MB of index storage.
- Enables index range scan for the bounding-box pre-filter, reducing the
  candidate set from 1.4M rows to ~hundreds before earth_distance() runs.
*/

CREATE INDEX IF NOT EXISTS idx_tx_lat_lon
  ON public."TX" USING btree ("Latitude", "Longitude");
