"""Match TV >= threshold to MT5 > threshold using overlapping live one-second peaks.

This is a trigger calibration, not a price conversion or historical TV reconstruction.
Uses only the standard library. Never modifies EA settings or sends orders.
"""
from __future__ import annotations

import argparse
from bisect import bisect_right
from dataclasses import dataclass
from datetime import datetime, timezone
import json
import math
from pathlib import Path


@dataclass(frozen=True)
class Sample:
    source: str
    reference: str
    symbol: str
    second: int
    point: float
    updates: int
    peak: float
    server: str


def read_samples(path: Path, source: str, reference: str) -> dict[int, Sample]:
    raw = path.read_bytes()
    encoding = "utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
    rows: dict[int, Sample] = {}
    for line in raw.decode(encoding, errors="replace").splitlines():
        if "SCAL|" not in line:
            continue
        parts = line[line.index("SCAL|"):].split("|")
        if len(parts) < 10 or parts[1] != source or parts[2] != reference:
            continue
        if parts[4] != "LIVE":
            raise ValueError("Calibration requires LIVE observations, not simulated/replayed timestamps.")
        try:
            second, point, updates, peak = int(parts[5]), float(parts[6]), int(parts[7]), float(parts[8])
        except ValueError as exc:
            raise ValueError("Malformed SCAL observation") from exc
        if second <= 0 or not math.isfinite(point) or point <= 0 or updates <= 0 or not math.isfinite(peak) or peak < 0:
            raise ValueError("Invalid SCAL observation")
        sample = Sample(source, reference, parts[3], second, point, updates, peak, parts[9].strip())
        if second in rows and rows[second] != sample:
            raise ValueError("Conflicting observations for one second; use one session/file per source.")
        rows[second] = sample
    if not rows:
        raise ValueError(f"No {source} samples for {reference} in {path}")
    if len({(s.point, s.symbol, s.server) for s in rows.values()}) != 1:
        raise ValueError("Source/Point Size changed inside recording; split the recording first.")
    return rows


def metrics(tp: int, fp: int, fn: int, tn: int) -> dict:
    precision = tp / (tp + fp) if tp + fp else 0.0
    recall = tp / (tp + fn) if tp + fn else 0.0
    return {"seconds": tp + fp + fn + tn, "tv_hot_seconds": tp + fn,
            "mt5_hot_seconds": tp + fp, "tp": tp, "fp": fp, "fn": fn, "tn": tn,
            "precision": precision, "recall": recall,
            "f1": 2 * precision * recall / (precision + recall) if precision + recall else 0.0}


def evaluate(pairs: list[tuple[float, float]], tv_threshold: float, mt5_threshold: float) -> dict:
    counts = [0, 0, 0, 0]
    for tv, mt5 in pairs:
        hot, pred = tv >= tv_threshold, mt5 > mt5_threshold
        counts[0 if hot and pred else 1 if pred else 2 if hot else 3] += 1
    return metrics(*counts)


def fit(pairs: list[tuple[float, float]], tv_threshold: float) -> tuple[float, dict]:
    # Search the actual editable 4-decimal thresholds without quadratic scans.
    ordered = sorted((mt5, tv >= tv_threshold) for tv, mt5 in pairs)
    speeds = [r[0] for r in ordered]
    prefix = [0]
    for _, hot in ordered:
        prefix.append(prefix[-1] + int(hot))
    candidates = {0.0}
    for speed in speeds:
        candidates.update((round(speed, 4), max(0.0, round(speed - 0.0001, 4))))
    best = None
    for threshold in sorted(candidates):
        index = bisect_right(speeds, threshold)
        tp = prefix[-1] - prefix[index]
        fp = len(speeds) - index - tp
        fn = prefix[index]
        result = metrics(tp, fp, fn, index - fn)
        rank = (result["f1"], -abs(result["mt5_hot_seconds"] - result["tv_hot_seconds"]), result["precision"])
        if best is None or rank > best[0]:
            best = (rank, threshold, result)
    assert best is not None
    return best[1], best[2]


def calibrate(tv: dict[int, Sample], mt5: dict[int, Sample], threshold: float = 10.0,
              min_seconds: int = 600) -> dict:
    if not math.isfinite(threshold) or threshold <= 0:
        raise ValueError("TV threshold must be a positive finite value")
    if not tv or not mt5:
        raise ValueError("Both live recordings are required")
    points = {s.point for s in list(tv.values()) + list(mt5.values())}
    references = {s.reference for s in list(tv.values()) + list(mt5.values())}
    if len(points) != 1 or len(references) != 1:
        raise ValueError("Use the same reference instrument and Point Size on both platforms")
    common = sorted(tv.keys() & mt5.keys())
    report = {"reference": next(iter(references)), "point_size": next(iter(points)),
              "tv_threshold": threshold, "tv_comparison": ">=", "mt5_comparison": ">",
              "measurement": "maximum observed Tick pts/s in each overlapping UTC second",
              "tv_symbol": next(iter(tv.values())).symbol,
              "mt5_symbol": next(iter(mt5.values())).symbol,
              "mt5_server": next(iter(mt5.values())).server,
              "paired_seconds": len(common), "status": "insufficient_data",
              "recommended_threshold": None,
              "backtest_status": "approximate_only_not_validated_against_historical_TV_timenow",
              "limitations": ["Only seconds observed on BOTH sources are compared; missing seconds are not filled with zero.",
                              "Uses chronological 70% fitting / 30% holdout, not identical per-tick values.",
                              "Synchronize the PC clock before capture; timestamps use UTC arrival/execution seconds.",
                              "One session does not establish a universal broker/instrument/time-of-day multiplier."]}
    if not common:
        report["reason"] = "No overlapping UTC seconds; record both platforms at the same time."
        return report
    start, end = common[0], common[-1]
    observed_union = {s for s in tv.keys() | mt5.keys() if start <= s <= end}
    report.update(start_utc=datetime.fromtimestamp(start, timezone.utc).isoformat(),
                  end_utc=datetime.fromtimestamp(end, timezone.utc).isoformat(),
                  overlap_fraction=len(common) / len(observed_union))
    if len(common) < min_seconds:
        report["reason"] = f"Need at least {min_seconds} paired observed seconds; collect longer."
        return report
    split = int(len(common) * 0.7)
    train = [(tv[s].peak, mt5[s].peak) for s in common[:split]]
    validation = [(tv[s].peak, mt5[s].peak) for s in common[split:]]
    if sum(t >= threshold for t, _ in train) < 20 or sum(t >= threshold for t, _ in validation) < 10:
        report["reason"] = "Not enough TV threshold hits (need >=20 fitting and >=10 holdout hot seconds)."
        return report
    candidate, fitted = fit(train, threshold)
    held = evaluate(validation, threshold, candidate)
    report.update(candidate_threshold=candidate, fitting=fitted, holdout=held)
    if report["overlap_fraction"] < 0.7 or held["f1"] < 0.7 or held["precision"] < 0.6 or held["recall"] < 0.6:
        report.update(status="poor_alignment_do_not_apply", reason="Coverage or holdout trigger agreement is too low.")
    else:
        report.update(status="provisional_live_calibration", recommended_threshold=candidate,
                      reason="Validate on another session before using as a stable setting; never auto-applied.")
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tv", type=Path, required=True, help="Copied Pine Logs text")
    parser.add_argument("--mt5", type=Path, required=True, help="SpeedCalibration CSV from MQL5/Files")
    parser.add_argument("--reference", required=True, choices=["CAPITALCOM:US30", "CAPITALCOM:NAS100"])
    parser.add_argument("--tv-threshold", type=float, default=10.0)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    try:
        report = calibrate(read_samples(args.tv, "TV", args.reference), read_samples(args.mt5, "MT5", args.reference), args.tv_threshold)
    except ValueError as exc:
        parser.error(str(exc))
    args.out.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{report['reference']}: {report['status']}; paired seconds={report['paired_seconds']}; report={args.out}")


if __name__ == "__main__":
    main()
