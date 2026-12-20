import json
import unittest
from unittest.mock import patch
import diagnostics as d


class Tests(unittest.TestCase):
    def test_events(self):
        for msg,expected in (("NVRM: Xid (PCI:0000:01:00): 31, pid=1",["xid",31]),
                             ("AER: error",["pcie",0]),("EDAC MC0: 1 CE error",["ecc",0]),
                             ("mce: Hardware Error",["mce",0]),("private",None)):
            self.assertEqual(d.classify(msg),expected)
        self.assertEqual(d.classify("[Errno 3] No such process in check",True),["placement-check",3])
        self.assertEqual(d.classify("[Errno 3] private",True),["placement-other",3])

    def test_journal_bounds(self):
        raw=json.dumps(dict(__REALTIME_TIMESTAMP="1234567",MESSAGE="vfio private"))+"\n"
        with patch("subprocess.check_output",return_value=raw.encode()*50):
            self.assertEqual(d.journal(),[[1234,"vfio",0]]*12)

    def test_rates(self):
        stats="device private mounted on /mnt/models with fstype nfs4\n READ: 4 4 0 0 0 0 0 44"
        self.assertEqual(d.storage("8 0 sda 2 0 0 4 3 0 0 6",stats),dict(disk=[5,10],read=[4,44]))
