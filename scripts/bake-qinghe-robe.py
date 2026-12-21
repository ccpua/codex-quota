#!/usr/bin/env python3
"""Bake directional garment and hair albedos from Qinghe's supplied turnaround."""
from pathlib import Path
import math
import subprocess
import sys

source, output = sys.argv[1:]
destination = Path(output)
destination.mkdir(parents=True, exist_ok=True)
raw = subprocess.check_output(['ffmpeg','-v','error','-i',source,'-f','rawvideo','-pix_fmt','rgb24','-frames:v','1','-'])
assert len(raw)==2048*1152*3
size=512

def pick(x,y):
    pos=((143+round(y))*2048+628+round(x))*3
    return raw[pos:pos+3]

def clamp(v): return min(255,max(0,round(v)))

def bake(name, project):
    frame=bytearray()
    for j in range(size):
        v=(j+.5)/size
        for i in range(size):
            u=(i+.5)/size
            a=2*math.pi*u
            s,c=math.sin(a),math.cos(a)
            color=project(s,c,v,u)
            frame.extend(clamp(k) for k in color)
    subprocess.run(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{size}x{size}','-i','-','-frames:v','1',str(destination/(name+'.png'))],input=frame,check=True)

def views(s,c,front,side,back):
    wf, ws, wb=max(0,c)**7,abs(s)**7,max(0,-c)**7
    w=wf+ws+wb
    return [(wf*front[k]+ws*side[k]+wb*back[k])/w for k in range(3)]

def upper(s,c,v,u):
    y=119+108*v
    frontWidth=36+8*math.sin(math.pi*v)-5*v
    return views(s,c,pick(186+frontWidth*s,y),pick(437-24*c,y+2),pick(724-35*s,y+2))

def lower(s,c,v,u):
    y=234+344*v
    frontWidth=36+61*v**.78
    # The side view has an arm over its forward middle. Sample the exposed
    # garment next to it, not the hand or sleeve shadow.
    sideWidth=(19+48*v) * (0.64 if 305<y<369 else 1)
    def cloth(x,y,toward):
        px=pick(x,y)
        if 295<y<371 and px[0]-px[1]>16 and px[0]-px[2]>25 and px[1]<188:
            for k in range(1,16):
                q=pick(x+toward*k*2,y)
                if q[0]-q[1]<14 or q[1]>=194:return q
            return pick(x+toward*24,376)
        return px
    front=cloth(183+frontWidth*s,y,-1 if s>0 else 1)
    side=cloth(445-sideWidth*c,y,1 if c>0 else -1)
    return views(s,c,front,side,pick(728-frontWidth*s,y+1))

def sleeve(sign):
    def project(s,c,v,u):
        x= (235 if sign>0 else 136) + sign*(30*v+4*v*v)
        y=137+182*v
        width=9+8*v+4*v*v
        a=pick(x+s*width,y)
        if c>=0:return a
        b=pick(724-sign*(52+46*v)-s*width*.68,y)
        return [(a[k]+b[k]*2)/3 for k in range(3)]
    return project

def hair(s,c,v,u):
    y=55+235*v
    width=19*(1-v**3)+2
    a=pick(726+s*width,y)
    b=pick(481-17*c+3*v,y)
    return [(a[k]*7+b[k])/8*0.88 for k in range(3)]

def neck(s,c,v,u):
    y=108+18*v
    r=9+4*v
    return views(s,c,pick(189+r*s,y),pick(428-6*c,y+2),pick(189-r*s,y+2))

for n,p in [('Neck',neck),('Bodice',upper),('Skirt',lower),('SleeveLeft',sleeve(-1)),('SleeveRight',sleeve(1)),('Hair',hair)]:
    bake(n,p)
