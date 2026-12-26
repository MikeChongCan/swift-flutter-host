"""Test branch only. Stop each plan before compilation, never change the product build."""
import subprocess, sys, os, time, queue, threading, pathlib
sys.stdout.reconfigure(encoding='utf-8', errors='replace')
stats = r'''
Get-Process swift*,clang*,*build* -ErrorAction SilentlyContinue | ForEach-Object {
  $p=$_
  Write-Output ("process={0} pid={1} CPU seconds={2} threads={3}" -f $p.ProcessName,$p.Id,$p.CPU,$p.Threads.Count)
  $p.Threads | Group-Object { if ($_.ThreadState -eq "Wait") { "Wait/" + $_.WaitReason } else { $_.ThreadState } } | ForEach-Object { Write-Output ("{0} {1}" -f $_.Count,$_.Name) }
  $p.Threads | Sort-Object { $_.TotalProcessorTime.TotalSeconds } -Descending | Select-Object -First 6 Id,ThreadState,WaitReason,TotalProcessorTime | Format-Table -AutoSize
}
'''
def sample():
    subprocess.run(['powershell','-NoProfile','-Command',stats],timeout=20)

def plan(n, jobs, show):
    base=['swift','build','--package-path',str(pathlib.Path('tests/gate0/swift').resolve()),'-c','release',
          '--scratch-path',os.path.join(os.environ['RUNNER_TEMP'],f'p{n}')]
    print('PROBE',n,'jobs',jobs,'show-bin-path',show,flush=True)
    if show:
        t=time.monotonic()
        subprocess.run(base+['--show-bin-path'],check=True,timeout=180)
        print('show-bin-path seconds',round(time.monotonic()-t,2),flush=True)
    cmd=base+['--product','gate0','-Xlinker','/LIBPATH:'+str(pathlib.Path('hostnet/rust/target/release').resolve())]
    if jobs: cmd+=['--jobs',str(jobs)]
    lines=queue.Queue()
    p=subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    def read():
        for line in p.stdout: lines.put(line)
        lines.put(None)
    threading.Thread(target=read,daemon=True).start()
    last=time.monotonic()
    start=None
    timeout=30
    while True:
        try: line=lines.get(timeout=timeout)
        except queue.Empty:
            print('Silence',round(time.monotonic()-last,1),flush=True)
            sample()
            if time.monotonic()-last>=180 and lines.empty() and start:
                print('RESULT stalled',n,flush=True)
                break
            continue
        if line is None: sys.exit('unexpected exit '+str(p.wait()))
        last=time.monotonic()
        print(line.decode(errors='replace').strip(),flush=True)
        if line.startswith(b'[Pre-planning') or line.startswith(b'[Planning '):
            if start is None: start=last
        if line.startswith(b'[Starting]') or (line.startswith(b'[Constructing ') and not line.startswith(b'[Constructing description')):
            print('RESULT complete',n,'seconds',round(last-start,3) if start else 'unknown',flush=True)
            break
    subprocess.run(['taskkill','/F','/T','/PID',str(p.pid)],check=True)
    p.wait(timeout=20)
    import shutil
    shutil.rmtree(base[-1],ignore_errors=True)
for n,(jobs,show) in enumerate([(None,True),(1,False),(2,True),(None,False),(1,True),(2,False)]*4):
    plan(n,jobs,show)
