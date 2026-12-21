import bpy, math, random, os
from math import sin,cos,pi,exp,sqrt
from mathutils import Vector
bpy.ops.object.select_all(action='SELECT');bpy.ops.object.delete(use_global=False)
random.seed(548)
D=os.environ.get('QH_OUTPUT') or os.path.dirname(os.path.abspath(__file__))
os.makedirs(D, exist_ok=True)
def rgb(h):
    v=[int(h[i:i+2],16)/255 for i in (0,2,4)]
    return tuple(x/12.92 if x<.04045 else ((x+.055)/1.055)**2.4 for x in v)
def mat(n,h,r=.48,metal=0,sss=0):
    m=bpy.data.materials.new(n);m.diffuse_color=(*rgb(h),1);m.use_nodes=True
    p=m.node_tree.nodes.get('Principled BSDF');p.inputs['Base Color'].default_value=m.diffuse_color
    p.inputs['Roughness'].default_value=r;p.inputs['Metallic'].default_value=metal
    p.inputs['Subsurface Weight'].default_value=sss
    p.inputs['Subsurface Radius'].default_value=(.017,.007,.003)
    return m
def weave(m,kind):
    nt=m.node_tree;p=nt.nodes.get('Principled BSDF')
    tex=nt.nodes.new('ShaderNodeTexNoise');tex.inputs['Scale'].default_value=740;tex.inputs['Detail'].default_value=2.2
    uv=nt.nodes.new('ShaderNodeTexCoord');nt.links.new(uv.outputs['Object'],tex.inputs['Vector'])
    b=nt.nodes.new('ShaderNodeBump');b.inputs['Strength'].default_value=.22;b.inputs['Distance'].default_value=.00022
    nt.links.new(tex.outputs['Fac'],b.inputs['Height']);nt.links.new(b.outputs['Normal'],p.inputs['Normal'])
    p.inputs['Sheen Weight'].default_value=.22 if kind!='skin' else 0
    p.inputs['Sheen Roughness'].default_value=.54
def mesh(n,verts,faces,m,col=None):
    me=bpy.data.meshes.new(n);me.from_pydata(verts,[],faces);me.update()
    ob=bpy.data.objects.new(n,me);bpy.context.collection.objects.link(ob);ob.data.materials.append(m)
    for poly in me.polygons:poly.use_smooth=True
    if col:
      a=me.color_attributes.new(name='HandPaint',type='FLOAT_COLOR',domain='POINT')
      for q,coords in zip(a.data,verts):q.color=(*col(*coords),1)
    return ob
def patch(n,nu,nv,f,m,col=None,thick=0):
    v=[f(i/nu,j/nv) for j in range(nv+1) for i in range(nu+1)]
    faces=[(j*(nu+1)+i,j*(nu+1)+i+1,(j+1)*(nu+1)+i+1,(j+1)*(nu+1)+i) for j in range(nv) for i in range(nu)]
    o=mesh(n,v,faces,m,col)
    if thick:
      mod=o.modifiers.new('Silk thickness','SOLIDIFY');mod.thickness=thick
    return o
def curveobj(n,paths,r,m,bevel=1):
    c=bpy.data.curves.new(n,'CURVE');c.dimensions='3D';c.resolution_u=1;c.bevel_depth=r;c.bevel_resolution=bevel;c.resolution_u=1
    o=bpy.data.objects.new(n,c);bpy.context.collection.objects.link(o);c.materials.append(m)
    for pts in paths:
      s=c.splines.new('POLY');s.points.add(len(pts)-1)
      for i,pt in enumerate(pts):
        p=s.points[i];p.co=(*pt[:3],1);p.radius=pt[3] if len(pt)>3 else 1
    return o
def ell(n,loc,scale,m,sub=32):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=sub,ring_count=16,location=loc)
    o=bpy.context.object;o.name=n;o.scale=scale;o.data.materials.append(m)
    for p in o.data.polygons:p.use_smooth=True
    return o
def sm(x):
    q=min(1,max(0,x));return q*q*(3-2*q)
def ga(x,s):
    return exp(-x*x/(s*s))
def interp(t,rows):
    i=next((i for i in range(len(rows)-1) if rows[i+1][0]>=t),len(rows)-2)
    a,b=rows[i],rows[i+1];dt=b[0]-a[0];u=max(0,min(1,(t-a[0])/dt));prev,nxt=rows[max(0,i-1)],rows[min(len(rows)-1,i+2)]
    ret=[]
    for k in range(1,len(a)):
      ta=(b[k]-prev[k])*dt/(b[0]-prev[0]);tb=(nxt[k]-a[k])*dt/(nxt[0]-a[0])
      ret.append((2*u**3-3*u*u+1)*a[k]+(u**3-2*u*u+u)*ta+(-2*u**3+3*u*u)*b[k]+(u**3-u*u)*tb)
    return ret
skin=mat('01 Face · hand painted continuous skin','e3aa8d',.48,sss=.09);weave(skin,'skin')
vt=skin.node_tree.nodes.new('ShaderNodeVertexColor');vt.layer_name='HandPaint';skin.node_tree.links.new(vt.outputs['Color'],skin.node_tree.nodes.get('Principled BSDF').inputs['Base Color'])
skin_nt=skin.node_tree;skin_n=skin_nt.nodes;skin_l=skin_nt.links
skin_bs=skin_n.get('Principled BSDF')
pores=skin_n.new('ShaderNodeTexNoise');pores.inputs['Scale'].default_value=2300;pores.inputs['Detail'].default_value=2.0
skin_l.new(skin_n.get('Texture Coordinate').outputs['Object'],pores.inputs['Vector'])
rough=skin_n.new('ShaderNodeMapRange');rough.inputs['To Min'].default_value=.44;rough.inputs['To Max'].default_value=.565
skin_l.new(pores.outputs['Fac'],rough.inputs['Value']);skin_l.new(rough.outputs[0],skin_bs.inputs['Roughness'])
colNoise=skin_n.new('ShaderNodeMixRGB');colNoise.blend_type='MULTIPLY';colNoise.inputs[0].default_value=.103
skin_l.new(vt.outputs['Color'],colNoise.inputs[1]);skin_l.new(pores.outputs['Fac'],colNoise.inputs[2]);skin_l.new(colNoise.outputs[0],skin_bs.inputs['Base Color'])
bodySkin=mat('Neck and hands · warm skin','d1a083',.53,sss=.10);weave(bodySkin,'skin')
lipmat=mat('Lips · apricot rose hue','b16859',.45,sss=.07)
lipDeep=mat('Wet line · tea rose','6c352b',.48)
dark=mat('Lash pigment, brows, dark roots','231610',.62)
nost=mat('Nostril ambient occlusion','947460',.61)
lid=mat('Eyelid transition · muted coral','ca8f75',.49,sss=.08)
sclera=mat('Warm ivory sclera','ccc0b2',.53)
pupil=mat('Pupil','0b0706',.26)
iris=mat('Caramel brown irises','30251c',.51)
irisDark=mat('Dark limbal boundary','241813',.43)
irisMats=[mat('Iris spokes %02d'%i,h,.36) for i,h in enumerate(['57402b','684230','503422','77523a','3f2b21'])]
tear=mat('Lacrimal edge','aa7060',.37)
hairBase=mat('Scalp under curves · chestnut black','201710',.68)
hairMats=[mat('Black-brown hair %02d'%i,h,r) for i,(h,r) in enumerate([('19110e',.55),('251912',.55),('2a1d15',.54),('35261c',.53),('413024',.58),('170f0c',.54)])]
ivory=mat('Ivory silk · shell','f3e3d2',.69);weave(ivory,'silk')
def jacquard(m):
    nt=m.node_tree;nodes=nt.nodes;links=nt.links
    coord=nodes.new('ShaderNodeTexCoord'); pat=nodes.new('ShaderNodeTexWave')
    pat.wave_type='RINGS';pat.rings_direction='Y';pat.wave_profile='SIN'
    pat.inputs['Scale'].default_value=58;pat.inputs['Distortion'].default_value=5.2
    pat.inputs['Detail'].default_value=3.4;pat.inputs['Detail Scale'].default_value=2.1
    links.new(coord.outputs['Object'],pat.inputs['Vector'])
    fc=nodes.new('ShaderNodeMapRange');fc.inputs['From Min'].default_value=.74;fc.inputs['From Max'].default_value=.93;fc.inputs['To Min'].default_value=.63;fc.inputs['To Max'].default_value=.76
    links.new(pat.outputs['Fac'],fc.inputs['Value']);links.new(fc.outputs[0],nodes.get('Principled BSDF').inputs['Roughness'])
jacquard(ivory)
base=mat('Ivory silk · warm underskirt','e6d3bf',.77);weave(base,'silk')
sleeveMat=mat('Ivory silk · sleeve chiffon','efddca',.69);weave(sleeveMat,'silk');jacquard(sleeveMat)
edge=mat('Ivory silk · raised rolled selvage','f5e9db',.51);weave(edge,'silk')
shadowcloth=mat('Ivory silk · shadow folds','d9c5ae',.77);weave(shadowcloth,'silk')
veil=mat('Silk organza · light passes through two layers','f3e4d3',.64)
weave(veil,'silk');jacquard(veil)
def translucent(m,fac):
    nt=m.node_tree;n=nt.nodes;l=nt.links
    out=n.get('Material Output'); mix=n.new('ShaderNodeMixShader');tr=n.new('ShaderNodeBsdfTransparent')
    tr.inputs[0].default_value=(*rgb('f1e6dc'),1)
    mix.inputs[0].default_value=fac
    l.new(n.get('Principled BSDF').outputs[0],mix.inputs[1]);l.new(tr.outputs[0],mix.inputs[2]);l.new(mix.outputs[0],out.inputs['Surface'])
translucent(veil,.38)
ribbonmat=mat('Ivory silk · ribbon','e9e1d7',.50);weave(ribbonmat,'silk')
pearl=mat('Pale pearl','e4ded3',.27,metal=.12)
silver=mat('Silver wire','cad5db',.25,metal=.80)
sole=mat('Ivory soft sole','bea78f',.75)
# Skull framing in scene metres. Separate cross-sectional depths give a
# non-projective profile; nasal, zygomatic and soft-tissue landmarks are displaced in 3D.
H=[(1.225,.087,.062,.080,.005),(1.302,.081,.071,.068,.003),
 (1.342,.068,.053,.053,-.003),(1.386,.043,.040,.051,-.004),
 (1.416,.033,.037,.049,-.005),(1.447,.032,.033,.056,-.001),
 (1.465,.0341,.039,.063,-.008),(1.475,.0429,.050,.072,-.015),(1.485,.050,.059,.078,-.021),
 (1.495,.0565,.061,.082,-.024),(1.511,.0615,.064,.089,-.025),
 (1.536,.068,.061,.098,-.028),(1.558,.072,.064,.101,-.030),
 (1.581,.072,.062,.105,-.031),(1.608,.070,.063,.102,-.029),
 (1.639,.061,.056,.091,-.026),(1.667,.045,.049,.061,-.021),
 (1.684,.003,.003,.007,-.012)]
def detail(x,z):
    a=abs(x)
    return (
      .0034*ga(a-.030,.016)*ga(z-1.572,.0062)+
      -.0115*ga(x,.0108)*ga(z-1.556,.035)+
      -.0170*ga(x,.0108)*ga(z-1.538,.0093)+
      -.0095*ga(a-.0114,.0065)*ga(z-1.5325,.0067)+
       .0038*ga(a-.0085,.0038)*ga(z-1.527,.0031)+
      -.0037*ga(x,.0041)*ga(z-1.522,.0075)+
      -.0048*ga(x,.022)*ga(z-1.511,.0115)+
       .0027*ga(x,.020)*ga(z-1.496,.0054)+
      -.0031*ga(x,.022)*ga(z-1.491,.007)+
       .0022*ga(a-.031,.017)*ga(z-1.570,.009)+
      -.0047*ga(a-.034,.018)*ga(z-1.588,.012)+
      -.0072*ga(a-.043,.021)*ga(z-1.5450,.022)+
       .0014*ga(a-.054,.012)*ga(z-1.516,.018))
def frontY(x,z):
    w,d,back,y=interp(z,H)
    v=min(.999,abs(x)/max(w,.0005))
    c=sqrt(1-v*v)
    return y-d*c**.51+detail(x,z)*sm(c/.62)
def facef(u,v):
    t=u*2*pi;z=H[0][0]+v**.80*(H[-1][0]-H[0][0]);w,d,b,y=interp(z,H);x=w*sin(t)
    if cos(t)>=0:return x,frontY(x,z),z
    return x,y+b*(-cos(t))**.91,z
def color(x,y,z):
    a=abs(x)
    front=sm((-.038-y)/.035)
    blush=.65*ga(a-.045,.018)*ga(z-1.548,.018)*front
    shadow=.45*ga(a-.033,.020)*ga(z-1.565,.0115)*front
    nose=.23*ga(x,.010)*ga(z-1.538,.009)*front
    chin=.20*ga(x,.024)*ga(z-1.479,.016)*front
    oral=.13*ga(x,.019)*ga(z-1.504,.018)*front
    c=rgb('ca997f')
    for w,target in [(blush,'d38b79'),(shadow,'bc826e'),(nose,'d79178'),(chin,'deb097'),(oral,'bc8172')]:
      q=rgb(target);c=tuple(a*(1-w)+b*w for a,b in zip(c,q))
    return c
patch('Continuous head, neck and upper chest sculpt',220,268,facef,skin,color)
# Eyes: sculpted lid rings follow the complete almond contour. Globe surface
# is clipped to the contour, keeping the aperture separate from the iris.
G=1.5719
for s in [-1,1]:
    def alm(u,top):
      a=2*u-1
      x=s*(.0292+.0182*a)
      z=G+.0010*a+(.00645 if top else -.00555)*sin(pi*u)**.87
      return x,z
    def eyeShell(x,z):
      a=(abs(x)-.0292)/.0182
      outerY=frontY(x,z)-.00073
      ctr=abs(x)-.0292
      cornea=.0026*ga(ctr,.0117)*ga(z-G,.0088)
      return outerY-cornea
    def eyeSurf(u,v):
      x,hi=alm(u,True);_,lo=alm(u,False);z=lo+(hi-lo)*v
      return x,eyeShell(x,z),z
    patch('Visible globe',64,24,eyeSurf,sclera)
    for top in [True,False]:
      def eyelidf(u,v):
        x,z=alm(u,top);a=2*u-1
        y=eyeShell(x,z)-.00032
        z2=z+v*(.0081 if top else -.0050)*(sin(pi*u)**.54)+.0008*v*(1 if top else -1)
        x2=x+s*v*a*.0022
        y2=frontY(x2,z2)-.00005
        return x2,y+(y2-y)*sm(v)-.00072*sin(pi*v)*sin(pi*u)**.58,z2
      lidOb=patch('Sculpted upper lid' if top else 'Sculpted lower lid',66,12,eyelidf,skin,color)
      margin=[(*eyelidf(i/60,.03),.64+.37*sin(pi*i/60)) for i in range(61)]
      curveobj('Upper lash waterline' if top else 'Lower waterline',[margin],.00054,dark if top else tear,2)
    # Iris retained beneath eyelid top. Clip each polar strip into aperture.
    ix=.0298;iz=1.5738
    def eyeDisc(u,v,rmax,d):
      a=u*2*pi;r=rmax*v;x=s*(ix+r*cos(a))
      f=(abs(x)-.0110)/.0364;_,hi=alm(f,True);_,lo=alm(f,False)
      z=max(lo+.00013,min(hi-.00012,iz+r*sin(a)))
      return x,eyeShell(x,z)-d,z
    patch('Rim of the chestnut iris',96,12,lambda u,v:eyeDisc(u,v,.00820,.00043),irisDark)
    patch('Iris coloured stroma',96,12,lambda u,v:eyeDisc(u,v,.00790,.00063),iris)
    for i,m in enumerate(irisMats):
      spokes=[]
      for j in range(24):
        a=(i+5*j+random.uniform(-.27,.27))/120
        v0=random.uniform(.44,.66);v1=random.uniform(.79,.988)
        spokes.append([(*eyeDisc(a+q*.002,v0+(v1-v0)*q,.00780,.00080),.3+.63*sin(pi*q)) for q in (0,.25,.5,.75,1)])
      curveobj('Iris pigment fibres',spokes,.000095,m,1)
    patch('Soft round pupil',64,8,lambda u,v:eyeDisc(u,v,.00324,.00099),pupil)
    for dx,dz,r in [(-.00162,.0028,.00062),(.0023,-.00065,.00025)]:
      x=s*ix+dx;z=iz+dz
      ell('Softbox corneal reflection', (x,eyeShell(x,z)-.00126,z),(r,.00029,r*.85),mat('Catchlight','ffeedc',.22),16)
    lashes=[]
    for i in range(57):
      u=(i+.4)/58;x,z=alm(u,True);y=eyeShell(x,z)
      a=2*u-1;ll=(.0039+.00225*u)*sin(pi*u)**.52*random.uniform(.69,1.23)
      lashes.append([(x+s*(a+.39*u)*ll*q**1.5,y-.0004-.62*ll*q,z+ll*(.2*q+.81*q*q),1-q*.94) for q in (0,.22,.46,.68,.85,1)])
    curveobj('Individual upper eyelashes',lashes,.00021,dark,1)
    brows=[]
    for i in range(420):
      u=random.random();a=random.random();x=s*(.0097+.045*u);z=1.590+.0058*sin(u*pi*.92)-.0026*u+(a-.5)*.0032*(1-u*.75)
      l=random.uniform(.0017,.0039)*(1-u*.65)
      brows.append([(x+s*l*q,frontY(x+s*l*q,z+l*.47*q)-.00030,z+l*.47*q,.21+.68*sin(pi*q)) for q in (0,.35,.68,1)])
    curveobj('Feathered tapered eyebrow hairs',brows,.000092,hairMats[3])
    # Ear pinna with concha and raised helix.
    def pinna(u,v):
      a=2*pi*u;w=.010*v;h=.019*v
      return s*(.071+.005*cos(a)*v+.005*sin(pi*v)-.001*v),-.035+w*cos(a)+.005*sin(a),1.548+h*sin(a)+.003*v*cos(a)
    patch('Pinna cartilage',48,20,pinna,bodySkin)
    curveobj('Helix with rolled edge',[[(*pinna(i/58,.82+.06*sin(i*pi/29)),.75) for i in range(59)]],.00275,bodySkin,3)
    ell('Concha recess',(s*.073,-.035,1.548),(.0022,.0049,.007),lid)
    x=s*.0109
    # Nostril openings sit in the underside of the alar wings.
    patch('Shallow nostril opening',42,8,lambda u,v:(lambda a: (a[0],frontY(a[0],a[1])-.00052,a[1]))((x+s*.0026*v*cos(2*pi*u),1.5298+.00115*v*sin(2*pi*u)+.0010*cos(2*pi*u)*v)),nost)
def lips(u,v,top):
    a=2*u-1;x=.0202*a
    mid=1.5086+.0010*ga(abs(a)-.38,.32)-.0014*ga(a,1.25)
    thick=(.0043+.0017*ga(abs(a)-.31,.24) if top else .00565+.00106*ga(a,.80))*(max(0,1-a*a)**.8)
    z=mid+v*thick*(1 if top else -1)
    return x,frontY(x,z)-(.00034+.00218*sin(pi*v)**.74)*(1-a*a),z
for t in [True,False]:patch('Cupid bow' if t else 'Full lower lip',80,16,lambda u,v:lips(u,v,t),lipmat)
curveobj('Mouth line',[[(lambda p:(p[0],p[1]-.00009,p[2],.75*sin(pi*i/60)**.5+.12))(lips(i/60,.00,False)) for i in range(61)]],.00035,lipDeep,2)
# Ivory crossed-collar jacket, separate stitched layer and visible upper throat.
torsoRows=[(.991,.112,.074,.097,.000),(1.055,.097,.069,.091,.004),
 (1.126,.097,.082,.093,.004),(1.191,.121,.089,.106,.006),(1.242,.143,.091,.111,.010),
 (1.283,.154,.094,.103,.011),(1.322,.157,.087,.081,.010),(1.345,.141,.068,.063,.006),
 (1.361,.100,.044,.056,.006),(1.384,.050,.038,.050,.000)]
def torso(u,v):
    t=(2*u-1)*pi
    near=ga(t,.95)
    frontMax=1.330-.032*ga(t,.42)+.066*sm(abs(t)/1.37)
    z=.992+(frontMax-.992)*v
    w,df,db,y=interp(z,torsoRows)
    wrinkle=.0018*sin(15*t+11*v)+.0021*sin(17*v-9*t)
    chest=.014*ga(z-1.244,.046)*ga(abs(t)-.39,.29)
    return w*sin(t),y-(df if cos(t)>=0 else db)*cos(t)-chest*near+wrinkle,z
patch('Fitted wrapped silk bodice',144,88,torso,ivory,thick=.0015)
# V reaches lateral nape; long overlap crosses the bust and disappears in sash.
for s in [-1,1]:
    guide=[(0,.047,-.019,1.392),(.13,.056,-.056,1.362),
      (.33,.044,-.087,1.326),(.53,.016,-.094,1.284),
      (.76,-.030,-.097,1.215),(1,-.076,-.072,1.093)]
    def collar(u,v):
      x,y,z=interp(v,guide);k=u-.40; x=s*x+s*k*(.032+.012*sin(pi*v));y+=.016*sm((v-.43)/.23) if s<0 else 0
      return x,y-k*.010-.0009*sin(u*pi)-(.0023 if s>0 else 0),z+k*.010
    patch('Crossed collar · left outer layer' if s>0 else 'Crossed collar · inner layer',13,65,collar,edge,thick=.00155)
    curveobj('Stitched collar hems',[[(*collar(u,i/70),.55) for i in range(71)] for u in (.06,.87)],.00036,ivory,1)
# Waist sash is actually wrapped in helical overlapping fabric bands.
def sash(u,v,j):
    t=2*pi*u;z=1.068+j*.012+.024*v+.004*sin(t+1.9*j)+.0017*cos(t*3)
    x=(.102+.001*j)*sin(t);y=.003-(.085+.0009*j)*cos(t)
    return x,y,z+.0017*sin(v*pi)
for j in range(4):patch('Wrap of silk sash %02d'%j,90,13,lambda u,v:sash(u,v,j),edge if j%2 else ivory,thick=.0014)
def sashTail(u,v,k):
    x=.015+k*.009+k*.057*v+.005*sin(v*9+.8*k)+(.012+.004*v)*(u-.5)
    y=-.088-.060*v+.006*cos(v*10+4*u)+.006*k
    return x,y,1.105-(.559+.073*k)*v-.009*sin(pi*u)*v**10
for k in [-1,1]:
    patch('Tied silk sash tail',18,84,lambda u,v:sashTail(u,v,k),ivory,thick=.0014)
    patch('Silk sash loop',38,15,lambda u,v:(.010+k*.027*sin(pi*u)+.012*(v-.5),-.096-.013*sin(pi*u)+.003*sin(pi*v),1.094+.020*sin(pi*u)+.007*(v-.5)),edge,thick=.0015)
ell('Sash knot',(.012,-.109,1.093),(.012,.010,.010),ivory)
# Two full-length layers; pleats taper and open around the foot.
def skirt(u,v,layer):
    t=2*pi*u
    z=1.084-(.999+.017*layer)*v
    a=.106+.153*v**.92+.010*layer*v
    b=.088+.106*v**.96+.008*layer
    t+=.034*sin(5*v+sin(t*7))*v+.011*sin(9*t)
    p=(.0036+.0138*v**1.24)*(sin(33*t+.56*sin(v*4.2+3*t))*.69+.31*sin(66*t+.35))
    f=.008*sin(t*9+3*v)*(v**1.4)+.009*v**4*cos(t*5)+layer*.005*v
    return (a+p+f)*sin(t),-(b+.78*p+f)*cos(t)+.012*v,z+(.007*cos(13*t)+.003*sin(29*t))*v**12
for layer,m in [(0,base),(1,ivory)]:
    patch('Pleated underskirt' if layer==0 else 'Silk outer skirt · 33 independent folds',316,110,lambda u,v:skirt(u,v,layer),m,thick=.0012)
    curveobj('Rolled pleated skirt hem',[[(*skirt(i/620,.986,layer),.63) for i in range(621)]],.00061,edge)
# Slightly diagonal gored organza overskirt with staggered open scallops
# against the opaque accordion-pleat skirt, from the three-view reference.
for j,s in enumerate([-1,1]):
    def cascade(u,v):
      arc=.19+.89*u+.48*v
      a=arc*s
      z=1.078-v*(.68+.26*sin(pi*(u*.67+.07)))-.021*v**8*sin(6*pi*u)
      _,_,z0=skirt(.00,0,1)
      v0=(z0-z)/1.016
      x,y,_=skirt((a%(2*pi))/(2*pi),v0,1)
      fullness=.004+.010*sin(pi*u)**2*sin(pi*v*.84)+.003*v*v*(1+cos(7*pi*u+5*v))
      return x+fullness*sin(a),y-fullness*cos(a),z
    patch('Staggered organza side panel',112,102,cascade,veil,thick=.00036)
    curveobj('Organza hand-rolled edging',[[(*cascade(i/191,.998),.58) for i in range(192)]],.00052,edge)
# A sleeve starts fitted high on the shoulder. As radius increases, the sleeve
# cross-section hangs down with asymmetric gravity folds without exposing an empty cone.
for s in [-1,1]:
  def sleeve(u,v,outer=True):
    a=2*pi*u
    x=s*(.118+.102*v+.0065*v*v)
    y=.006-.048*v+.014*sin(pi*v)
    z=1.335-.408*v
    width=.027+.019*sm(v/.30)+.024*v
    hanging=.027+.263*v**2.65
    cf=cos(a);sn=sin(a)
    ext=(.007*sin(8*a+v*9)*v+.0036*sin(13*a-13*v)*v)
    hx=cf*(width+ext)*.99+ .040*v**3*max(0,sn)**1.2
    hy=sn*(width*1.13+ext)
    falling=(max(0,cf*.58+sn*.61+.38)**1.52)*hanging
    return x+s*hx,y+hy,z-falling+ .008*cos(3*a+4*v)*v
  patch('Wide hanging sleeve',144,84,sleeve,sleeveMat,thick=.00135)
  curveobj('Rolled sleeve hem',[[(*sleeve(i/260,.999),.79) for i in range(261)]],.00088,edge,2)
  # Outer fold drapes down from the elbow along the front lateral sleeve.
  def sleeveVeil(u,v):
    pv=.34+.66*v
    t=.06+.49*u+.07*v
    xx,yy,zz=sleeve(t,pv)
    w=.006+.005*sin(pi*u)*sin(pi*v)
    return xx+s*w*cos(pi*u),yy-w-.002*v,zz-.026*v*(sin(pi*u)**2)-.012*v**12
  patch('Outer draping translucent sleeve fold',86,82,sleeveVeil,veil,thick=.00036)
  curveobj('Transparent sleeve fold edging',[[(*sleeveVeil(i/151,.998),.58) for i in range(152)]],.00050,edge)
  # Hand is one palm with separately articulated fingers flowing off it.
  def hand(u,v):
    t=u*2*pi;z=.956-.085*v;y=-.052-.005*v
    w,d=interp(v,[(0,.015,.012),(.26,.014,.012),(.62,.026,.013),(1,.020,.008)])
    return s*(.218+w*cos(t)+.004*v),y+d*sin(t),z
  patch('Wrist and shaped palm',48,32,hand,bodySkin)
  for j in range(4):
    x=s*(.204+.0106*j);y=-.061+.0035*j;z=.881+.0024*j
    L=[.042,.049,.044,.034][j]
    def finger(u,v):
      t=2*pi*u;r=(.0059-.0024*v)*(max(.045,cos(max(0,(v-.76)/.24)*pi/2))**.55)
      return x+s*(.003*v+(r*cos(t))),y-.012*v*v+r*.73*sin(t),z-L*v
    patch('Tapered finger · jointed rest',28,20,finger,bodySkin)
    ell('Subtle satin fingernail', (x+s*.003,y-.012,.881+.0024*j-L+.006),(.0037,.00155,.0062),lipmat,16)
  patch('Relaxed thumb',28,20,lambda u,v:(s*(.204-.014*v-.004*v*v+.008*(1-.60*v)*cos(2*pi*u)),-.060-.025*v+.006*(1-.58*v)*sin(2*pi*u),.907-.036*v),bodySkin)
  foot=ell('Silk round toe',(s*.059,-.035,.041),(.045,.098,.036),ivory)
  ell('Soft shoe sole',(s*.059,-.033,.015),(.045,.098,.007),sole)
# Deep brunette scalp with centre part and a half-up twist. Hair paths follow
# the signed scalp coordinates; lighter fibres are discrete geometry (not a texture).
def hairCap(a,v):
    e=abs((a+pi)%(2*pi)-pi)
    low=1.544+.078*ga(e,1.47)+.006*ga(e,.29)+.009*ga(e-1.23,.42)+.0024*sin(5*a)+.0013*cos(11*a)
    z=low+(1.700-low)*sin(v*pi/2)- .0012*ga(e,.059)*sin(pi*v)**.48
    r=cos(pi*v/2)**.68
    x=(.075+.003*sin(a)**2)*r*sin(a)
    y=-.025-(.076 if cos(a)>0 else .115)*r*cos(a)
    return x,y,z
patch('Fitted sculpted hair cap',140,65,lambda u,v:hairCap(u*2*pi,v),hairBase)
# Crown bun skewed towards back, then sweeps back to one pin on the crown.
def bun(u,v):
    a=u*2*pi;b=(v-.5)*pi
    return .051*sin(a)*cos(b),.047-.044*cos(a)*cos(b)+.009*sin(b),1.663+.038*sin(b)+.009*sin(a)*cos(b)
patch('Half-up bun volume',100,64,bun,hairBase)
# Back hair sheet hugs the back without entering the sash or shoulders. Preceding
# work had a painted solid shape: this is covered with distinct tapered splines.
def fall(u,v,r=0):
    w=u*2*pi
    taper=.62+.38*sm(v/.12) - .40*v**4
    x=.085*sin(w)*taper
    y=.073+.031*sin(pi*v)+.045*v**.63+.017*cos(w)*taper + r*cos(w)
    z=1.641-.817*v+.078*sin(w)**2*v**6+.005*sin(w*6)*v**11
    x+=.0025*sin(v*7+6*u)*sin(v*pi*.56)+.007*v
    return x,y,z
patch('Long hair inner mass',128,95,lambda u,v:fall(u,v,-.001),hairBase,thick=.00042)
grooms=[[] for _ in hairMats]
for n in range(15800):
    phase=random.random()*2*pi
    rOff=random.uniform(.00035,.00310)
    if n<10800:
      direction=random.choice((-1,1));rootv=random.uniform(.01,.944)
      reach=random.uniform(.93,2.69)
      # Centre part falls toward the hairline at the temple, then sweeps to
      # the nape pin. Slight section waves, not radial crown streaks.
      ar=random.uniform(.0,.047)
      def line(q):
        a=direction*(ar+(reach-ar)*q)
        v=rootv*(1-.67*sin(pi*q*.68)**1.47)+.045*sin(q*pi)+.034*q*rootv
        return a,v
    else:
      a0=random.uniform(-pi,pi);end=random.uniform(.72,.998);dv=random.uniform(.003,.24)
      def line(q):
        a=a0+.020*sin(phase+q*10)*sin(pi*q)
        return a,dv+(end-dv)*q
    pts=[]
    for j in range(31):
      q=j/30;aa,vv=line(q);x,y,z=hairCap(aa,min(.999,vv))
      rad=rOff*(.70+.30*sin(pi*q))
      pts.append((x+rad*sin(aa),y-rad*cos(aa),z+rad*.52,.16+.96*sin(pi*max(.018,q))**.39))
    grooms[random.choices(range(6),weights=[37,24,17,12,3,13])[0]].append(pts)
for n in range(2900):
    u=random.random();v=random.random()
    pts=[]
    for j in range(22):
      q=j/21;t=(u+q*.31)%1
      x,y,z=bun(t,.05+.90*min(.995,max(0,v+.10*sin(q*pi))))
      fac=1.016+random.random()*.010
      pts.append((x*fac,.047+(y-.047)*fac,1.663+(z-1.663)*fac,.34+.80*sin(pi*q)))
    grooms[random.choices(range(6),weights=[27,23,17,12,3,18])[0]].append(pts)
for n in range(14800):
    u=random.random();st=random.uniform(0,.10);en=random.uniform(.915,1.022)
    dep=random.uniform(.0019,.0080);phase=random.random()*2*pi
    w=random.uniform(.0004,.0033)
    pts=[]
    for j in range(25):
      q=j/24;v=st+(en-st)*q
      x,y,z=fall(u,v,dep*sin(pi*q)**.56+.0008)
      x+=w*sin(q*10+phase)*sin(pi*q)**.40
      pts.append((x,y,z,.32+.65*sin(pi*max(.025,q))**.42))
    grooms[random.choices(range(6),weights=[24,26,16,10,6,18])[0]].append(pts)
# Front wisps are modelled individually and curve in front of the temple; only
# a very fine subset crosses the cheek like the photographic references.
for s in [-1,1]:
  for j in range(74):
    r=random.random();b=random.random()
    x0=s*(.048+.014*r);z0=1.616-.013*r+.007*b
    L=random.uniform(.066,.136)*(1.14-.17*b);sweep=random.uniform(.007,.022)
    pts=[]
    for i in range(31):
      q=i/30;x=x0+s*(sweep*sin(1.9*q)-.007*q*q+.003*sin(q*9+r*5))
      z=z0-L*q
      yy=min(-.055,frontY(min(abs(x),.069),min(1.674,max(1.473,z))))-.0035-.011*sin(q*pi)**.83+.006*q
      pts.append((x,yy,z,(1-q)**.57+.063))
    grooms[j%6].append(pts)
  for j in range(0):
    q0=random.random();pts=[]
    for k in range(39):
      q=k/38;x=s*(.054+.010*q0-.081*q)
      z=1.581+.006*q0-.040*sin(q*pi*.82)-.004*q
      pts.append((x,frontY(x,z)-.006-.007*q+.00035*j,z,(1-q)**.61+.027))
    grooms[2+j%3].append(pts)
for k,group in enumerate(grooms):
    curveobj('Strand groom %02d · %d individual fibres'%(k+1,len(group)),group,.000127 if k!=4 else .00011,hairMats[k],0)
# Thin ivory silk ribbon and clustered pearl clasp at the midpoint of gathered hair.
for k in range(7):
    a=2*pi*k/7
    ell('Pearl-set rear tie',(.000+cos(a)*.007,.102+(.002 if k%2 else .000),1.625+sin(a)*.005),(.0038,.0034,.0034),pearl,16)
for s in [-1,1]:
    def hairRibbon(u,v):
      x=s*(.005+.009*v)+.011*sin(3.2*v)*v+(u-.5)*.012*(1-.38*v)
      y=fall(.0,v*.69,.0085)[1]+.002+v*.002+.003*sin(7.1*v+u*1.7)*v
      z=1.623-(.563+.058*s)*v+.0015*sin(u*pi)
      return x,y,z
    patch('Silk hair ribbon · rear',18,78,hairRibbon,ribbonmat,thick=.0008)
    curveobj('Ribbon finished edges',[[(*hairRibbon(u,k/82),.74) for k in range(83)] for u in (.03,.97)],.00026,edge)
    # Drop chain earrings: separate oval links alternate orientations through the fall.
    x=s*.0745;y=-.047;z=1.535
    ell('Earring ear stud',(x,y,z),(.0019,.0016,.0019),silver,16)
    links=[]
    for j in range(19):
      links.append([(x+(.00084 if j%2 else .00022)*cos(2*pi*i/12)+s*.000061*j,
                      y+(.00028 if j%2 else .00088)*cos(2*pi*i/12)-.00021*j,
                      z-.00325*(j+1)+.00196*sin(2*pi*i/12)) for i in range(13)])
    curveobj('Silver teardrop chain',links,.00021,silver,1)
    ell('Faceted pearl drop',(x+s*.00116,y-.004,z-.067),(.0018,.00155,.0031),pearl,20)
# beauty mark left cheek, integrated as submillimetre pigment detail
bx=.048;bz=1.553
ell('Cheek beauty mark',(bx,frontY(bx,bz)-.00020,bz),(.00059,.00030,.00062),lipDeep,16)
# Neutral atelier lighting, deliberately no reference image projected on the sculpt.
scene=bpy.context.scene
floor=mat('Studio · twilight parchment','ada098',.78)
bpy.ops.mesh.primitive_plane_add(size=200,location=(0,0,.004))
bpy.context.object.name='Studio floor';bpy.context.object.data.materials.append(floor)
def look(obj,at):
    obj.rotation_euler=(Vector(at)-obj.location).to_track_quat('-Z','Y').to_euler()
def area(n,xyz,at,e,size,color):
    data=bpy.data.lights.new(n,'AREA');data.energy=e;data.shape='DISK';data.size=size;data.color=color
    o=bpy.data.objects.new(n,data);bpy.context.collection.objects.link(o);o.location=xyz;look(o,at)
area('Large warm key',(-1.30,-1.8,2.8),(0,0,1.33),205,1.71,(1,.91,.84))
area('Cool broad camera bounce',(2.3,-1.25,2.06),(0,0,1.2),66,1.67,(.79,.87,1))
area('Hair rim / separation',(-1.25,1.61,2.44),(0,0,1.50),162,1.23,(1,.86,.71))
area('Bounce near face',(.12,-1.7,1.44),(0,0,1.6),13,1.28,(1,.95,.91))
world=bpy.data.worlds.new('Neutral studio ambient');world.use_nodes=True;world.node_tree.nodes['Background'].inputs['Color'].default_value=(.40,.45,.52,1);world.node_tree.nodes['Background'].inputs['Strength'].default_value=.235;scene.world=world
cams={}
def cam(n,loc,at,sc):
    c=bpy.data.cameras.new(n);c.type='ORTHO';c.ortho_scale=sc;o=bpy.data.objects.new(n,c);bpy.context.collection.objects.link(o);o.location=loc;look(o,at);cams[n]=o
cam('front',(0,-4.8,.990),(0,0,.864),1.88)
cam('left',(-4.6,-.02,.990),(0,0,.864),1.88)
cam('back',(0,4.8,.990),(0,0,.864),1.88)
cam('portrait',(-.19,-2.9,1.60),(0,-.018,1.549),.364)
cam('groom',(.52,2.2,1.764),(0,.024,1.521),.512)
scene.camera=cams['front'];scene.render.engine='CYCLES'
scene.cycles.samples=36;scene.cycles.use_denoising=True
scene.cycles.max_bounces=8;scene.cycles.transparent_max_bounces=8;scene.cycles.transmission_bounces=4
scene.view_settings.view_transform='AgX'
scene.render.image_settings.file_format='PNG';scene.render.resolution_percentage=100
scene.render.resolution_x=650;scene.render.resolution_y=900
# Leave the editable file openable without any reference, mesh textures or hidden dependencies.
bpy.ops.wm.save_as_mainfile(filepath=D+'/Qinghe-standing.blend',compress=True)
target=os.environ.get('QH_VIEW','portrait')
for name in target.split(','):
    scene.camera=cams[name]
    if name in ['portrait','groom']:
      scene.render.resolution_x=820;scene.render.resolution_y=820
    else:
      scene.render.resolution_x=570;scene.render.resolution_y=860
    scene.render.filepath=D+'/'+name+'.png';bpy.ops.render.render(write_still=True)
