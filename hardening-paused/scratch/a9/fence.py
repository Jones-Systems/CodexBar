import sys,os,unittest
sys.path.insert(0,os.getcwd()); sys.dont_write_bytecode=True
import test_build_jobs as t, build_jobs as jobs
from unittest.mock import patch
class F(t.BuildJobsTests):
    def test_cancel_while_recording(self):
        real=os.fsync; started=[]
        def cancel(fd): real(fd); raise SystemExit(143)   # SIGTERM/Ctrl-C handler firing here
        with patch.object(jobs.os,"fsync",side_effect=[SystemExit(143)]):
            with self.assertRaises(SystemExit):
                with jobs.admission(["swift","build"],cleanup_proved=lambda: True):
                    started.append(1)
        print("child started:",bool(started),"record:",(self.directory/"lock/compiler.lock").read_text().strip())
        try:
            with jobs.admission(["swift","build"]): print("next build admitted")
        except jobs.AdmissionError as e: print("next build refused:",str(e).split(' in ')[0])
s=unittest.TestSuite([F("test_cancel_while_recording")]); unittest.TextTestRunner().run(s)
