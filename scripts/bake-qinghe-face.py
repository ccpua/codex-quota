#!/usr/bin/env python3
"""Project the supplied Qinghe face close-up onto the curved head's UV atlas."""
import math
from pathlib import Path
import subprocess
import sys

image, output = sys.argv[1:]
raw = subprocess.check_output(['ffmpeg','-v','error','-i',image,'-f','rawvideo','-pix_fmt','rgb24','-frames:v','1','-'])
w = 2048
assert len(raw) == 2048*1152*3, "Expected the supplied 2048 × 1152 character sheet."
n = 512
base = (194,151,126)
atlas = bytearray()
def smooth(x):
    t=min(1,max(0,x))
    return t*t*(3-2*t)
for j in range(n):
    v = j/(n-1)
    sy = round(166 + 234*v)
    for i in range(n):
        angle=2*math.pi*(i/(n-1)-.5)
        width=83-28*smooth((v-.63)/.34)
        sx=round(1801 + 8*v + width*math.sin(angle))
        k=(sy*w+sx)*3
        weight=smooth((1.39-abs(angle))/.48)
        atlas.extend(round(base[c]+(raw[k+c]-base[c])*weight) for c in range(3))
subprocess.run(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{n}x{n}','-i','-','-frames:v','1',output],input=atlas,check=True)
