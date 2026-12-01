"""Write the synthetic 100-walk backup used in the restore memory profile."""

import argparse
from datetime import datetime, timedelta
import json
from pathlib import Path


def timestamp(value):
    return value.isoformat(timespec="milliseconds") + "Z"


def rows(table):
    for walk in range(100):
        sid = f"00000000-0000-4000-8000-{walk:012}"
        start = datetime(2026, 1, 1) + timedelta(days=walk)
        if table == "sessions":
            yield dict(
                id=sid, started_at=timestamp(start),
                ended_at=timestamp(start + timedelta(minutes=120)),
                status="completed", tracking_mode="balanced", timezone="UTC",
                total_distance_m=8200, duration_s=7200, moving_time_s=7000,
                stationary_time_s=200, avg_speed_mps=1.17,
                valid_sample_count=2200, median_accuracy_m=5, notes="합성 산책",
            )
        elif table == "location_samples":
            for index in range(2200):
                yield dict(
                    id=2200 * walk + index + 1, session_id=sid,
                    ts=timestamp(start + timedelta(seconds=3 * index)),
                    lat=round(37 + index * 0.000001, 6), lon=127.123457,
                    accuracy_m=5.0, speed_mps=1.17, altitude_m=32.0,
                    is_filtered_out=0,
                )
        elif table == "minute_windows":
            for index in range(120):
                yield dict(
                    session_id=sid, window_start=timestamp(start + timedelta(minutes=index)),
                    duration_s=60, partial=0, sample_count=20, raw_sample_count=20,
                    distance_m=70, avg_speed_mps=1.17, max_speed_mps=1.3,
                    stationary_ratio=0.0, quality="high", hypothesis_label="walk_steady",
                    hypothesis_confidence=0.9, evidence_json="[]", user_confirmed=0,
                    user_exclusion_id=None,
                )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new file to create")
    path = parser.parse_args().output
    with path.open("x", encoding="utf-8") as output:
        output.write('{"export_kind":"sanbo_backup","backup_schema_version":2,'
                     '"database_schema_version":6,"exported_at":"2026-05-01T00:00:00Z","tables":{')
        for index, table in enumerate(("sessions", "location_samples", "minute_windows",
                                       "places", "route_exclusions")):
            if index:
                output.write(",")
            output.write(json.dumps(table) + ":[")
            for row_index, row in enumerate(rows(table)):
                if row_index:
                    output.write(",")
                output.write(json.dumps(row, separators=(",", ":"), ensure_ascii=False))
            output.write("]")
        output.write("}}")
    print(f"{path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
