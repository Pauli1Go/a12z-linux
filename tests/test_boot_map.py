import contextlib, importlib.machinery, importlib.util, io, pathlib, random, subprocess, sys, tempfile, unittest, os
from unittest import mock
P = str(pathlib.Path(__file__).resolve().parents[1] / "rootfs/overlay/usr/local/sbin/a12z-boot-map")
l = importlib.machinery.SourceFileLoader("bm", P); sys.dont_write_bytecode = True
bm = importlib.util.module_from_spec(importlib.util.spec_from_loader("bm", l)); l.exec_module(bm)
FF = """Filesystem type is: ef53
File size of x is 32768 (8 blocks of 4096 bytes)
 ext:     logical_offset:        physical_offset: length:   expected: flags:
   0:        0..       4:        100..       104:      5:
   1:        5..       7:         20..        22:      3:        105: last,eof
x: 2 extents found
"""

class T(unittest.TestCase):
    def test_parse_and_translate(self):
        f = bm.file_pieces(FF); self.assertEqual(f, [(0, 100, 5), (5, 20, 3)])
        # the root's own pieces cut the first file piece after two blocks
        dm = bm.dm_pieces("0 816 linear 259:0 80000\n816 800 linear 259:0 8000\n")
        self.assertEqual(bm.physical(f, dm), [(10100, 2), (1000, 3), (10020, 3)])
    def test_refuses(self):
        for bad in (FF.replace("last,eof", "unwritten,last"), FF.replace("   1:        5..", "   1:        6.."), "nothing"):
            with self.assertRaises(ValueError): bm.file_pieces(bad)
        with self.assertRaises(ValueError): bm.physical([(0, 100, 5)], [(0, 804, 80000)])
        with self.assertRaises(ValueError): bm.physical([(0, 0, 1)], [(0, 8, 80001)])
        with self.assertRaises(ValueError): bm.encode([(i * 9, 1) for i in range(341)])

    def test_installation_without_map(self):
        """An installation from before the map: a clear message, then one run puts it right"""
        def run(*cmd):
            if cmd[0] == "dmsetup": return "0 80000 linear 259:0 80000\n"
            if cmd[-1].endswith(".map"): return "   0:        0..       0:        500..       500:      1:             last,eof\n"
            return FF
        def go(*args):
            err = io.StringIO()
            with mock.patch.object(sys, "argv", ["a12z-boot-map", *args]), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err): bm.main()
            return err.getvalue()
        with tempfile.TemporaryDirectory() as d, mock.patch.multiple(bm, IMG=d + "/b.img", MAP=d + "/b.map", LBA=d + "/lba", run=run), mock.patch.object(os, "geteuid", lambda: 0):
            pathlib.Path(d, "lba").write_text("10100\n")
            with self.assertRaisesRegex(SystemExit, "is missing: run a12z-boot-map once"): go("--check")
            self.assertIn("A12Z_BOOT_LBA works until", go())
            self.assertEqual(pathlib.Path(d, "lba").read_text(), "10500\n"); self.assertEqual(go("--check"), ""); self.assertEqual(go(), "")
            pathlib.Path(d, "b.map").write_bytes(bytes(4096))
            with self.assertRaisesRegex(SystemExit, "moved"): go("--check")

    @unittest.skipUnless(os.environ.get("CHAINLOAD_TEST"), "needs the host build of m1n1's chainload.rs")
    def test_m1n1_reads_it(self):
        exe, r = os.environ["CHAINLOAD_TEST"], random.Random(5)
        with tempfile.TemporaryDirectory() as d:
            img, disk, out = d + "/v", d + "/disk", d + "/out"
            size = 64 << 20; subprocess.run(["truncate", "-s", str(size), img], check=True)
            subprocess.run(["mkfs.vfat", "-F", "16", "-n", "A12ZBOOT", img], check=True, capture_output=True)
            new, old = r.randbytes(15_000_003), r.randbytes(9_000_001)
            for n, b, t in (("old.bin", old, "202612200101.00"), ("new.bin", new, "202612220101.00")):
                pathlib.Path(d, n).write_bytes(b); subprocess.run(["touch", "-t", t, d + "/" + n], check=True)
                subprocess.run(["mcopy", "-m", "-i", img, d + "/" + n, "::" + n], check=True)
            blocks, cuts = size // 4096, sorted(r.sample(range(1, size // 4096), 330))
            parts = [(a, b - a) for a, b in zip([0] + cuts, cuts + [blocks])]; order = parts[:]; r.shuffle(order)
            pos, where = 50, {}
            for a, n in order: where[a] = pos; pos += n + r.randrange(1, 9)
            v = pathlib.Path(img).read_bytes(); m = [(where[a], n) for a, n in parts]
            with open(disk, "wb") as f:
                f.truncate((pos + 9) * 4096)
                for a, n in parts: f.seek(where[a] * 4096); f.write(v[a * 4096:(a + n) * 4096])
                f.seek(7 * 4096); f.write(bm.encode(m))
                bad = bytearray(bm.encode(m)); bad[40] ^= 1; f.seek(8 * 4096); f.write(bad)
                f.seek(9 * 4096); f.write(bm.encode(m[1:]))                       # another volume start
                f.seek(10 * 4096); f.write(bm.encode(m[:3]))                      # map too short
                k = next(i for i, (a, n) in enumerate(parts) if a + n > 4500)          # inside new.bin
                f.seek(11 * 4096); f.write(bm.encode(m[:k] + [(1 << 40, m[k][1])] + m[k + 1:]))  # beyond the disk
            go = lambda s: subprocess.run([exe, disk, s, out], capture_output=True, text=True, timeout=60)
            self.assertEqual(go("a12zmap:7;*").returncode, 0); self.assertEqual(pathlib.Path(out).read_bytes(), new)
            self.assertEqual(go("a12zmap:7;old.bin").returncode, 0); self.assertEqual(pathlib.Path(out).read_bytes(), old)
            for s in ("8", "9", "10", "11", "12", "999999999", "x"): self.assertEqual(go(f"a12zmap:{s};*").returncode, 3, s)
            # the form with one piece still works
            with open(disk, "ab") as f: base = f.tell() // 4096; f.write(v)
            self.assertEqual(go(f"a12z:{base};*").returncode, 0); self.assertEqual(pathlib.Path(out).read_bytes(), new)
            self.assertEqual(go("a12z:50;*").returncode, 3)

if __name__ == "__main__":
    unittest.main()
