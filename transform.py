#!/usr/bin/env python3
"""
Transform tinysampler.csv into the Import_CSV_Headers output format
by resolving fieldX_name values through fields_map.csv aliases.

Usage: python3 transform.py

Reads:  tinysampler.csv, fields_map.csv, Import_CSV_Headers.csv
Writes: output.csv
"""

import csv
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent

def load_alias_map(fields_map_path):
    """Build a dict: lowercase alias -> canonical_fieldname."""
    alias_to_canonical = {}
    with open(fields_map_path, newline="", encoding="utf-8") as f:
        reader = csv.reader(f)
        header = next(reader)
        for row in reader:
            if len(row) < 3:
                continue
            canonical = row[2].strip()
            if not canonical:
                continue
            alias_to_canonical[canonical.lower()] = canonical
            for cell in row[3:]:
                alias = cell.strip()
                if alias:
                    alias_to_canonical[alias.lower()] = canonical
    return alias_to_canonical

def load_output_headers(headers_path):
    """Read the single-row output header file and return the list of column names."""
    with open(headers_path, newline="", encoding="utf-8") as f:
        reader = csv.reader(f)
        return [h.strip() for h in next(reader)]

def transform(tinysampler_path, fields_map_path, headers_path, output_path):
    alias_map = load_alias_map(fields_map_path)
    output_headers = load_output_headers(headers_path)
    output_header_set = {h.lower(): h for h in output_headers}

    fixed_columns = [
        "Add_Number", "St_Name", "St_PosTyp", "StNam_Full", "StNam_Fu",
        "Inc_Muni", "County", "State", "Zip_Code", "ParcelSrc", "Parcel_ID",
        "Longitude", "Latitude", "DateUpdate", "NAD_Source", "NAD_Sour",
        "DataSet_ID", "Full_Address", "parcel_id",
        "streetviewurl1", "streetviewurl2", "streetviewurl3",
    ]

    stats = {"rows": 0, "fields_mapped": 0, "fields_unmapped": 0, "unmapped_names": set()}

    with open(tinysampler_path, newline="", encoding="utf-8") as fin, \
         open(output_path, "w", newline="", encoding="utf-8") as fout:

        reader = csv.DictReader(fin)
        writer = csv.DictWriter(fout, fieldnames=output_headers, extrasaction="ignore")
        writer.writeheader()

        for row in reader:
            out = {h: "" for h in output_headers}

            # 1. Copy fixed columns that exist in both input and output
            for col in fixed_columns:
                if col in row:
                    # Match case-insensitively to output headers
                    out_key = output_header_set.get(col.lower())
                    if out_key:
                        out[out_key] = row[col]

            # 2. Process fieldX_name / fieldX_data pairs
            for i in range(1, 11):
                name_key = f"field{i}_name"
                data_key = f"field{i}_data"
                field_name = (row.get(name_key) or "").strip()
                field_data = (row.get(data_key) or "").strip()

                if not field_name:
                    continue

                # Look up canonical name via alias map
                canonical = alias_map.get(field_name.lower())

                resolved = False
                if canonical:
                    out_col = output_header_set.get(canonical.lower())
                    if out_col:
                        out[out_col] = field_data
                        stats["fields_mapped"] += 1
                        resolved = True

                if not resolved:
                    direct = output_header_set.get(field_name.lower())
                    if direct:
                        out[direct] = field_data
                        stats["fields_mapped"] += 1
                        resolved = True

                if not resolved:
                    stats["fields_unmapped"] += 1
                    if canonical:
                        stats["unmapped_names"].add(f"{field_name} -> {canonical} (neither in output)")
                    else:
                        stats["unmapped_names"].add(f"{field_name} (no alias match)")

            writer.writerow(out)
            stats["rows"] += 1

    return stats

if __name__ == "__main__":
    base = SCRIPT_DIR
    tinysampler = base / "tinysampler.csv"
    fields_map = base / "fields_map.csv"
    headers = base / "Import_CSV_Headers.csv"
    output = base / "output.csv"

    print(f"Reading inputs from: {base}")
    stats = transform(tinysampler, fields_map, headers, output)

    print(f"\nDone! Wrote {stats['rows']} rows to {output}")
    print(f"  Fields successfully mapped: {stats['fields_mapped']}")
    print(f"  Fields not mapped: {stats['fields_unmapped']}")
    if stats["unmapped_names"]:
        print(f"  Unmapped field names:")
        for name in sorted(stats["unmapped_names"]):
            print(f"    - {name}")

    # Show a preview of the output
    print(f"\n--- Output Preview (first 3 rows, non-empty columns only) ---")
    with open(output, newline="", encoding="utf-8") as f:
        reader = csv.DictReader(f)
        for i, row in enumerate(reader):
            if i >= 3:
                break
            filled = {k: v for k, v in row.items() if v}
            print(f"\nRow {i+1}:")
            for k, v in filled.items():
                print(f"  {k}: {v}")
