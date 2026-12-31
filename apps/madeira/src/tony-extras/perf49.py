"""Summarize a fixed number of 5s render intervals after reaching the same scene."""
from pathlib import Path
import argparse,re,json
def intervals(lines):
 row={}
 for line in lines:
  m=re.search(r'ml1108 ([0-9.]+)s: presents=([0-9]+)',line)
  if m:
   row=dict(seconds=float(m[1]),frames=int(m[2]))
   continue
  if not row:continue
  for name,p in {'ecl_ms':r'ml1119 caller thread per frame: ExecuteCommandLists ([0-9.]+) ms','metal_ms':r'encode split per frame: Metal encode calls ([0-9.]+) ms','chains':r'encode-batch per frame: ([0-9]+) chains','wait_ms':r'ml1109 sync per frame: .*?game blocked ([0-9.]+) ms'}.items():
   m=re.search(p,line)
   if m:row[name]=float(m[1])
  if len(row)==6:
   yield row
   row={}
def report(rows):
 n=sum(i['frames'] for i in rows)
 t=sum(i['seconds'] for i in rows)
 assert n>0 and t>0
 return dict(samples=len(rows),frames=n,seconds=round(t,1),fps=round(n/t,2),**{k:round(sum(i[k]*i['frames'] for i in rows)/n,2) for k in ('ecl_ms','metal_ms','chains','wait_ms')})
if __name__=='__main__':
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('log',type=Path,nargs='+')
 parser.add_argument('-n',type=int,default=5)
 a=parser.parse_args()
 assert a.n>0
 for path in a.log:
  rows=list(intervals(path.read_text(errors='replace').splitlines()))
  assert len(rows)>=a.n, 'Not enough completed samples'
  print(path.name,json.dumps(report(rows[-a.n:])))
