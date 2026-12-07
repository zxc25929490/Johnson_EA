import tempfile
import unittest
from pathlib import Path

from calibrate_speed import Sample, calibrate, read_samples


def observation(source, second, peak, point=1.0):
    return Sample(source, "CAPITALCOM:US30", source + "_SYMBOL", second, point, 2, peak, source + "_SERVER")


class CalibrationTests(unittest.TestCase):
    def paired(self, transform=lambda v: v * 3.0):
        # Synthetic fixture only; not market data or a real conversion estimate.
        tv, mt5 = {}, {}
        for n in range(1000):
            second, peak = 1800000000 + n, float(n % 20)
            tv[second] = observation("TV", second, peak)
            mt5[second] = observation("MT5", second, transform(peak))
        return tv, mt5

    def test_chronological_holdout_and_strict_boundary(self):
        result = calibrate(*self.paired())
        self.assertEqual(result["status"], "provisional_live_calibration")
        self.assertEqual(result["holdout"]["f1"], 1.0)
        self.assertEqual(result["fitting"]["seconds"], 700)
        self.assertEqual(result["holdout"]["seconds"], 300)
        self.assertLess(result["recommended_threshold"], 30)
        self.assertGreaterEqual(result["recommended_threshold"], 27)
        self.assertIn("not_validated", result["backtest_status"])

    def test_no_data_no_threshold(self):
        tv, mt5 = self.paired()
        result = calibrate(dict(list(tv.items())[:100]), dict(list(mt5.items())[:100]))
        self.assertEqual(result["status"], "insufficient_data")
        self.assertIsNone(result["recommended_threshold"])
        result = calibrate(tv, {s + 10000: observation("MT5", s + 10000, r.peak) for s, r in mt5.items()})
        self.assertEqual(result["paired_seconds"], 0)

    def test_no_hot_samples(self):
        tv, mt5 = self.paired()
        tv = {s: observation("TV", s, 1) for s in tv}
        self.assertIsNone(calibrate(tv, mt5)["recommended_threshold"])

    def test_holdout_degradation_not_recommended(self):
        tv, mt5 = self.paired()
        for i, s in enumerate(sorted(mt5)):
            if i >= 700:
                mt5[s] = observation("MT5", s, 0 if tv[s].peak >= 10 else 100)
        result = calibrate(tv, mt5)
        self.assertEqual(result["status"], "poor_alignment_do_not_apply")
        self.assertIsNone(result["recommended_threshold"])

    def test_point_mismatch(self):
        tv, mt5 = self.paired()
        mt5 = {s: observation("MT5", s, r.peak, 0.1) for s, r in mt5.items()}
        with self.assertRaises(ValueError):
            calibrate(tv, mt5)

    def test_logs_prefix_and_duplicate(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "tv.txt"
            line = "[2027-01-15T00:00:00]: SCAL|TV|CAPITALCOM:US30|CAPITALCOM:US30|LIVE|1800000000|1|2|12.5|TradingView"
            path.write_text(line + "\n" + line, encoding="utf-8-sig")
            rows = read_samples(path, "TV", "CAPITALCOM:US30")
            self.assertEqual(len(rows), 1)
            self.assertEqual(rows[1800000000].peak, 12.5)
            path.write_text(line + "\n" + line.replace("|12.5|", "|13.5|"), encoding="utf-8")
            with self.assertRaises(ValueError):
                read_samples(path, "TV", "CAPITALCOM:US30")

    def test_reject_replay_and_nonfinite(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "samples.csv"
            for mode, peak in (("TESTER", "10"), ("LIVE", "nan")):
                path.write_text(f"SCAL|MT5|CAPITALCOM:US30|US30.cash|{mode}|1800000000|1|2|{peak}|Broker", encoding="utf-16")
                with self.assertRaises(ValueError):
                    read_samples(path, "MT5", "CAPITALCOM:US30")

    def test_pine_csv_keeps_summary_with_raw_ticks(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "pine-logs.csv"
            path.write_text(
                'Date,Message\n'
                '2027-01-15,"SCALTICKS|TV|CAPITALCOM:US30|1800000000|1|1,1800000000000,52000,,,"\n'
                '2027-01-15,"SCAL|TV|CAPITALCOM:US30|CAPITALCOM:US30|LIVE|1800000001|1|2|12.5|TradingView|TICKS|'
                '2,1800000001000,52000,0,1000,0;3,1800000001040,52000.5,0.5,40,12.5"\n',
                encoding="utf-8",
            )
            rows = read_samples(path, "TV", "CAPITALCOM:US30")
            self.assertEqual(set(rows), {1800000001})
            self.assertEqual(rows[1800000001].peak, 12.5)
            self.assertEqual(rows[1800000001].server, "TradingView")


if __name__ == "__main__":
    unittest.main()
