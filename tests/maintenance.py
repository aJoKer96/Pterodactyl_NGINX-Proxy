"""Offline regression tests for the maintenance checker."""
import datetime as dt
import runpy
import unittest
from pathlib import Path
from unittest.mock import patch

mod = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'scripts/maintenance.py'))


class MonitorTest(unittest.TestCase):
    def test_build(self):
        check = mod['check_build']
        for hours in (2, 60, None):
            runs = []
            if hours:
                stamp = dt.datetime.now(dt.timezone.utc) - dt.timedelta(hours=hours)
                runs.append({'updated_at': stamp.isoformat()})
            with patch.dict(check.__globals__, get_json=lambda url: {'workflow_runs': runs}):
                if hours == 2:
                    check('fixture/test')
                else:
                    with self.assertRaises(ValueError):
                        check('fixture/test')

    def test_pma(self):
        check = mod['check_pma']
        if 'ARG PHPMYADMIN_VERSION=' not in (Path(__file__).resolve().parents[1] / 'Dockerfile').read_text():
            with patch.dict(check.__globals__, get_json=lambda url: self.fail('unexpected request')):
                check()
            return
        with patch.dict(check.__globals__, get_json=lambda url: {'version': '99.9.9'}):
            with self.assertRaises(ValueError):
                check()


if __name__ == '__main__':
    unittest.main()
