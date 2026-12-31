from pathlib import Path as P
p=P('core/src/CefWing/App/CefViewRenderApp.cpp')
s=p.read_text(encoding='utf-8-sig')
if '#include "origin.h"' not in s:
 s='#include "origin.h"\n'+s.replace('  // [Javascript Context]', '''  // Only expose the renderer to the launcher's official top-level HTTPS pages.
  if (!frame || !frame->IsMain() || !permitted_store(frame->GetURL().ToString())) return;
  // [Javascript Context]''')
 s=s.replace('  bool handled = false;', '''  if (!frame || !frame->IsMain() || !permitted_store(frame->GetURL().ToString())) return false;
  bool handled = false;''')
 p.write_text(s)
