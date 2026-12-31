from pathlib import Path as P
import subprocess,concurrent.futures as c,sys
root=P('sdk/libcef_dll')
src=[f for f in root.rglob("*.cc") if "test" not in f.parts and "test" not in f.stem and not f.stem.endswith('_mac') and (not 'wrapper' in f.parts or f.stem in ['libcef_dll_wrapper','libcef_dll_wrapper2','cef_message_router','cef_closure_task'])]
src+=list(P("core/src/CefWing").glob("*/CefView*.cpp"))
def one(f):
 o=P('obj')/(f.stem+'.o')
 if o.exists() and o.stat().st_mtime>f.stat().st_mtime:return
 with open(o.with_suffix('.log'),'wb') as e:
  ret=subprocess.run(['bash','cc.sh','-c',str(f),'-o',str(o)],stdout=e,stderr=e)
  ret.check_returncode()
print(len(src),flush=True)
with c.ThreadPoolExecutor(max_workers=7)as ex:list(ex.map(one,src))
