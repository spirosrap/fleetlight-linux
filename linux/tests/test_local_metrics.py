import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fleetlight.probe import collect_metrics, process_times, program_memory, top_processes


class LocalMetricsTests(unittest.TestCase):
    def test_linux_metrics_do_not_launch_commands(self):
        with patch("fleetlight.probe.command", side_effect=AssertionError("Unexpected subprocess")):
            metrics = collect_metrics("Linux")
        self.assertGreater(metrics["metrics_checked_at"], 0)
        self.assertGreater(metrics["uptime"], 0)
        self.assertGreaterEqual(metrics["memory_percent"], 0)
        self.assertLessEqual(metrics["memory_percent"], 100)
        self.assertNotIn("checked_at", metrics)
        self.assertNotIn("services", metrics)

    def test_a_program_counts_its_shared_memory_once(self):
        # Four browser processes mapping the same 100 pages of program file, each holding 50 pages of its own.
        rows = [("brave", 0, 150, 100)] * 4 + [("editor", 0, 80, 20)]
        self.assertEqual(program_memory(rows, 4096), {"brave": [(4 * 50 + 100) * 4096, 4], "editor": [80 * 4096, 1]})

    def test_the_largest_shared_part_stands_for_the_program(self):
        rows = [("brave", 0, 300, 250), ("brave", 0, 120, 100)]
        self.assertEqual(program_memory(rows, 1)["brave"], [50 + 20 + 250, 2])

    def test_process_sizes_are_read_with_their_shared_part(self):
        stat = lambda name, pages: f"7 ({name}) S " + " ".join(["0"] * 10) + " 30 12 " + " ".join(["0"] * 8) + f" {pages} 0\n"
        with tempfile.TemporaryDirectory() as folder:
            for pid, name, pages, statm in (("7", "brave", 150, "900 150 100 1 0 60 0"), ("8", "odd (name)", 40, None), ("9", "more", 30, "90 30 75 1 0 9 0")):
                (Path(folder) / pid).mkdir()
                (Path(folder) / pid / "stat").write_text(stat(name, pages))
                if statm:
                    (Path(folder) / pid / "statm").write_text(statm + "\n")
            (Path(folder) / "self").mkdir()
            found = process_times(folder)
        self.assertEqual(found, {"7": ("brave", 42, 150, 100), "8": ("odd (name)", 42, 40, 0), "9": ("more", 42, 30, 30)})

    def test_largest_programs_are_listed_by_what_they_hold(self):
        rows = {"1": ("brave", 0, 1000, 900), "2": ("brave", 0, 1000, 900), "3": ("brave", 0, 1000, 900), "4": ("editor", 0, 1500, 100)}
        with patch("fleetlight.probe.process_times", return_value=rows), patch("fleetlight.probe.os.sysconf", return_value=1):
            found = top_processes("Linux")
        self.assertEqual(found["memory"], [["editor", 1500, 1], ["brave", 1200, 3]])
