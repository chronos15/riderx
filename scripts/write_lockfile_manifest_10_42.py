#!/usr/bin/env python3
from __future__ import annotations
from pathlib import Path
import hashlib, json, sys
from datetime import datetime, timezone
ROOT=Path(__file__).resolve().parents[1]
FILES=['apps/client_app/pubspec.lock','apps/driver_app/pubspec.lock','apps/admin_panel/package-lock.json']
missing=[p for p in FILES if not (ROOT/p).is_file()]
if missing:
    print('[FAIL] Lockfiles ausentes: '+', '.join(missing)); raise SystemExit(1)
items=[]
for rel in FILES:
    p=ROOT/rel
    items.append({'path':rel,'sha256':hashlib.sha256(p.read_bytes()).hexdigest(),'bytes':p.stat().st_size})
out={'stage':'10.42','releaseCandidate':'RC1.1','generatedAt':datetime.now(timezone.utc).isoformat(),'files':items}
p=ROOT/'artifacts/release_candidate/LOCKFILES_MANIFEST.json'; p.parent.mkdir(parents=True,exist_ok=True)
p.write_text(json.dumps(out,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
print('[OK] Manifesto de lockfiles criado em '+str(p.relative_to(ROOT)))
