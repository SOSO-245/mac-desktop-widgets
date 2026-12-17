#!/usr/bin/env python3
"""Isolated no-network, no-install test of the actual executable and in-process panels."""
import argparse
import os
from pathlib import Path
import resource
import statistics
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument("app",type=Path)
parser.add_argument("--bench", help="'all', 'none' or comma-separated module suffixes")
parser.add_argument("--seconds",type=int,default=15)
args=parser.parse_args()
binary=args.app.resolve()/'Contents/MacOS/HomeAtlasToolbox'
args.seconds=max(5,min(90,args.seconds))
profile='''(version 1)
(allow default)
(deny network-outbound (remote ip))
(deny network-bind (local ip))
(deny process-exec (regex #"/(macmon|lsregister|pluginkit|codesign|security|curl|python3?|open)$"))
'''
resource.setrlimit(resource.RLIMIT_CORE,(0,0))
with tempfile.TemporaryDirectory(prefix='desktop-host-tests-') as temp:
    env=dict(os.environ,HOME=temp,CFFIXED_USER_HOME=temp,TMPDIR=temp,NSUnbufferedIO='YES')
    if args.bench:
        env.update(DESK_CHECK_SET=args.bench,DESK_CHECK_SECONDS=str(args.seconds))
    else:
        env.pop('DESK_CHECK_SET',None)
    proc=subprocess.Popen(['/usr/bin/sandbox-exec','-p',profile,str(binary),'--self-test'],env=env,cwd=temp,stdout=subprocess.PIPE,text=True)
    samples=[]
    for line in proc.stdout:
        print(line.rstrip(),flush=True)
        if not line.startswith('READY '):continue
        start=time.monotonic()
        while proc.poll() is None and time.monotonic() < start+args.seconds-0.3:
            stats=subprocess.check_output(['ps','-p',str(proc.pid),'-o','rss=,pcpu=,time='],text=True).split()
            if len(stats)==3:
                m,s=stats[2].split(':')
                samples.append((time.monotonic(),float(stats[0])/1024,float(stats[1]),int(m)*60+float(s)))
            time.sleep(1)
    if proc.wait():raise SystemExit('isolated host failed '+str(proc.returncode))
    if args.bench:
        assert len(samples)>2
        elapsed=samples[-1][0]-samples[0][0]
        avg=100*(samples[-1][3]-samples[0][3])/elapsed
        print('hidden preview',args.bench,'n',len(samples),'CPU delta %.2f%%, mean RSS %.1f MiB, max %.1f MiB'%(avg,statistics.mean(x[1] for x in samples),max(x[1] for x in samples)))
