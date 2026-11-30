#!/usr/bin/env python3
"""Refresh bundled UTC+8 solar-term dates from the HKO public calendar tables."""
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib.request import urlopen, Request
import re, time, tempfile
terms=['小寒','大寒','立春','雨水','驚蟄','春分','清明','穀雨','立夏','小滿','芒種','夏至','小暑','大暑','立秋','處暑','白露','秋分','寒露','霜降','立冬','小雪','大雪','冬至']
cache=Path(tempfile.gettempdir())/'codex-quota-hko-solar-terms'
cache.mkdir(parents=True,exist_ok=True)
def fetch(year):
    path=cache/f'{year}.txt'
    if path.exists(): raw=path.read_bytes()
    else:
        for attempt in range(3):
            try:
                url=f'https://www.hko.gov.hk/tc/gts/time/calendar/text/files/T{year}c.txt'
                raw=urlopen(Request(url,headers={'User-Agent':'CodexQuotaCalendar/1.0'}),timeout=25).read()
                path.write_bytes(raw); break
            except Exception:
                if attempt==2: raise
                time.sleep(1)
    text=raw.decode('utf-8-sig')
    found=[]
    for line in text.splitlines():
        bits=line.split()
        if len(bits)>=4 and bits[-1] in terms:
            match=re.match(r'(\d+)年(\d+)月(\d+)日',bits[0])
            assert match, (year,line)
            y,m,d=map(int,match.groups())
            found.append((terms.index(bits[-1]),m,d))
    found.sort()
    assert len(found)==24 and [i for i,m,d in found]==list(range(24)),(year,found)
    assert all(m==i//2+1 for i,m,d in found)
    return year,[d for i,m,d in found]
# Taipei Astronomical Museum's published 1900 row supplements HKO's 1901–2100 tables.
# Source URL is retained in SolarTermsData.swift.
records={1900:[6,20,4,19,6,21,5,20,6,21,6,22,7,23,8,23,8,23,9,24,8,23,7,22]}
with ThreadPoolExecutor(max_workers=4) as pool:
    futures=[pool.submit(fetch,y) for y in range(1901,2101)]
    for f in as_completed(futures):
        year,days=f.result();records[year]=days
        if (len(records)-1)%25==0: print(f'Validated {len(records)-1}/200 HKO annual tables',flush=True)
lines=['// Day-of-month records for the 24 solar terms, in January-to-December order.','// Source: Hong Kong Observatory, https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm','// Each annual source: https://www.hko.gov.hk/tc/gts/time/calendar/text/files/T{year}c.txt','// Civil dates use UTC+08:00 as published by HKO. Retrieved 2026-11-17.','// Supplemental 1900 row: Taipei Astronomical Museum, solar-term table (1900 row).', '// https://www-ws.gov.taipei/Download.ashx?icon=..pdf&n=6ZaP5pyI56%2BA5rCj6KGoLnBkZg%3D%3D&u=LzAwMS9VcGxvYWQvNDM5L3JlbGZpbGUvNDc1NTcvNzk3MDY5OS9jMGZiN2JhMC1iNTU1LTQyNjctYWUwMi0zNzIyNTU3ZDhjMTgucGRm', 'enum SolarTermTables {','    static let days: [Int: [Int]] = [']
for year,days in sorted(records.items()): lines.append(f'        {year}: [{", ".join(map(str,days))}],')
lines+=['    ]','}']
(Path(__file__).resolve().parents[1]/'SolarTermsData.swift').write_text('\n'.join(lines)+'\n')
print('Wrote 1900–2100 solar-term tables.',flush=True)
