import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import placement108 as p


class PlacementTests(unittest.TestCase):
    def test_vanishing_task_during_enumeration(self):
        with tempfile.TemporaryDirectory() as tmp:
            proc = Path(tmp)
            for tid in range(100, 145):
                (proc/"task"/str(tid)).mkdir(parents=True)

            def read(path):
                cpu = int(path.parent.name) - 100
                if cpu == 44:
                    raise ProcessLookupError(3, "No such process")
                return f"CPU {cpu}/KVM"

            with patch.object(Path, "read_text", read):
                self.assertEqual(p.threads(proc), {i: i+100 for i in range(44)})
                (proc/"task"/"102").rmdir()
                with self.assertRaisesRegex(ValueError, "vCPU count"):
                    p.threads(proc)
            with patch.object(Path, "read_text", side_effect=PermissionError):
                with self.assertRaises(PermissionError):
                    p.threads(proc)

    def test_lost_affinity_target_still_fails(self):
        with patch.object(p.os, "sched_getaffinity", side_effect=ProcessLookupError):
            with self.assertRaises(ProcessLookupError):
                p.check({0:100})

    def test_numa(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/"maps").write_text("1000000000-2000000000 rw-p\n3000000000-4000000000 rw-p\n")
            good = "1000000000 bind:0 anon=4 N0=4\n3000000000 bind:1 anon=2 N1=2\n"
            (root/"numa_maps").write_text(good)
            self.assertEqual(p.memory(root), [4, 2])
            for bad in ("N0=1 N1=1", "N0=2", "", "N1=0"):
                (root/"numa_maps").write_text(good.replace("N1=2", bad))
                with self.assertRaises(ValueError):
                    p.memory(root)

    def test_rollback(self):
        state = {1:{1,2}, 2:{1,2}}
        def apply(tid, mask):
            if tid == 2:
                raise PermissionError()
            state[tid] = mask
        with patch.object(p.os, "sched_getaffinity", side_effect=state.get), patch.object(
                p.os, "sched_setaffinity", side_effect=apply):
            with self.assertRaises(PermissionError):
                p.pin({0:1, 1:2}, lambda *_:None)
        self.assertEqual(state[1], {1,2})

    def test_new_process_only(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(p, "OUT", Path(tmp)), \
             patch.object(p, "identity") as identity, patch.object(p, "pin") as pin, \
             patch.object(p, "threads", return_value={}), patch.object(p, "gpu"), \
             patch.object(p, "layout"), patch.object(p, "topology"), \
             patch.object(p, "memory", return_value=[1, 2]), patch.object(p, "check") as check:
            identity.return_value = (Path(tmp), "123-456", [])
            watcher = p.Watch()
            watcher.sample()
            watcher.sample()
            p.Watch().sample()
            pin.assert_called_once()
            check.side_effect = ValueError("drift")
            with self.assertRaises(ValueError):
                watcher.sample()
            pin.assert_called_once()
            check.side_effect = None
            identity.return_value = (Path(tmp), "123-789", [])
            watcher.sample()
            self.assertEqual(pin.call_count, 2)

    def test_same_process_wrong_mask(self):
        with patch.object(p.os, "sched_getaffinity", return_value=set(range(88))):
            with self.assertRaisesRegex(ValueError, "affinity drift"):
                p.check({0: 123})

    def test_live_arguments(self):
        args = ["-device","vfio-pci,host=0000:08:00.0,id=hostpci0"]
        for node, span in enumerate(("0-21","22-43")):
            args += ["-object",f"memory-backend-ram,id=ram-node{node},size=65536M,host-nodes={node},policy=bind",
                     "-numa", f"node,nodeid={node},cpus={span},memdev=ram-node{node}"]
        p.layout(args)
        for old, new in [("08:00","09:00"),("host-nodes=1","host-nodes=0"),("22-43","21-43")]:
            with self.assertRaises(ValueError):
                p.layout([x.replace(old,new) for x in args])
