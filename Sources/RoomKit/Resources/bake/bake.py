"""Computes the images of the realistic mode with Blender (5.3 or later).

blender -b --factory-startup --disable-autoexec --python-exit-code 1 -P bake.py -- room.json

room.json: `resources` and `output` folders (relative to the file), `objects` (assetID, position, rotationY, scale and,
for models, path), `cameras` (name: position, orientation x y z w, vertical field of view), optional `width`,
`samples`, `armSamples`. `frame` on an object names the picture that it shows. See scripts/realistic/room.json for the default room.

For each camera and each light (day, night, lamp) it writes, in linear light:
  .base     the room with black covers and black pictures in the frames
  .gain     what white covers and pictures add
  -X.delta  what changes when the arm goes from its rest to position X
  -X.label  what a white record label adds with the arm at position X
and scene.json (where covers and objects are in the image) and tone.png (the AgX tone curve).
Images that already exist in `output` are kept: a stopped run can be continued.
"""
import bpy, sys, math, os, json
import numpy as np
from mathutils import Vector, Quaternion, Matrix
a=sys.argv[sys.argv.index('--')+1:]
cfg=json.load(open(a[0])); HERE=os.path.dirname(os.path.abspath(a[0]))
RES,OUT=(os.path.join(HERE,cfg[k]) for k in ('resources','output')); GEO=RES+'/bake'; TEX=cfg.get('textures',GEO+'/textures')
W,SPP,ARMSPP=cfg.get('width',2560),cfg.get('samples',160),cfg.get('armSamples',64); ASPECT=cfg.get('aspect',1.6)
DESK=cfg.get('decor')=='desk'  # smooth plaster, a pale deck, a long ledge under the cover
os.makedirs(OUT,exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene; col=sc.collection
def P(x,y,z): return Vector((x,-z,y))
lin=lambda c:tuple(((v/12.92) if v<=.04045 else ((v+.055)/1.055)**2.4) for v in c)
def img(path,data=False):
    i=bpy.data.images.load(path,check_existing=True)
    if data: i.colorspace_settings.name='Non-Color'
    return i
def mat(name):
    m=bpy.data.materials.new(name); m.use_nodes=True
    n=m.node_tree.nodes; b=next((x for x in n if x.type=='BSDF_PRINCIPLED'),None)
    return m,m.node_tree,b
def tex(t,image,vec=None):
    n=t.nodes.new('ShaderNodeTexImage'); n.image=image
    if vec: t.links.new(vec,n.inputs['Vector'])
    return n
def mapping(t,scale,kind='UV',rot=0):
    c=t.nodes.new('ShaderNodeTexCoord'); m=t.nodes.new('ShaderNodeMapping')
    m.inputs['Scale'].default_value=scale; m.inputs['Rotation'].default_value=(0,0,rot)
    t.links.new(c.outputs[kind],m.inputs['Vector']); return m.outputs['Vector']
def noise(t,scale,vec=None,detail=6):
    n=t.nodes.new('ShaderNodeTexNoise'); n.inputs['Scale'].default_value=scale; n.inputs['Detail'].default_value=detail
    if vec: t.links.new(vec,n.inputs['Vector'])
    return n.outputs[0]
def ramp(t,fac,lo,hi,a0=0,a1=1):
    n=t.nodes.new('ShaderNodeMapRange'); t.links.new(fac,n.inputs[0])
    for k,v in zip(range(1,5),(lo,hi,a0,a1)): n.inputs[k].default_value=v
    return n.outputs[0]
def mathn(t,op,x,y):
    n=t.nodes.new('ShaderNodeMath'); n.operation=op
    for k,v in ((0,x),(1,y)):
        if isinstance(v,(int,float)): n.inputs[k].default_value=v
        else: t.links.new(v,n.inputs[k])
    return n.outputs[0]
def pbr(name,d,r,n,vec_scale,kind='UV',tint=(1,1,1),nstr=1,rmul=1,radd=0,rot=0,sat=1,val=1):
    m,t,b=mat(name); v=mapping(t,vec_scale,kind,rot)
    c=tex(t,img(d),v); h=t.nodes.new('ShaderNodeHueSaturation'); h.inputs['Saturation'].default_value=sat; h.inputs['Value'].default_value=val
    t.links.new(c.outputs[0],h.inputs['Color'])
    mx=t.nodes.new('ShaderNodeVectorMath'); mx.operation='MULTIPLY'; mx.inputs[1].default_value=tint
    t.links.new(h.outputs[0],mx.inputs[0]); t.links.new(mx.outputs[0],b.inputs['Base Color'])
    rr=tex(t,img(r,True),v)
    smudge=ramp(t,noise(t,2.5,None,8),.3,.7,-.06,.08)
    t.links.new(mathn(t,'ADD',mathn(t,'ADD',mathn(t,'MULTIPLY',rr.outputs[0],rmul),radd),smudge),b.inputs['Roughness'])
    nn=tex(t,img(n,True),v); nm=t.nodes.new('ShaderNodeNormalMap'); nm.inputs['Strength'].default_value=nstr
    t.links.new(nn.outputs[0],nm.inputs['Color']); t.links.new(nm.outputs[0],b.inputs['Normal'])
    return m,t,b
def box(name,lo,hi,m,bevel=0):
    (x0,y0,z0),(x1,y1,z1)=lo,hi
    bpy.ops.mesh.primitive_cube_add(size=1); o=bpy.context.object; o.name=name
    o.scale=(abs(x1-x0),abs(z1-z0),abs(y1-y0)); o.location=P((x0+x1)/2,(y0+y1)/2,(z0+z1)/2)
    bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    if bevel:
        b=o.modifiers.new('b','BEVEL'); b.width=bevel; b.segments=3
    o.data.materials.append(m); return o
# ---------- room
wall,t,b=pbr('wall',RES+'/textures/wall_diffuse.jpg',RES+'/textures/wall_roughness.jpg',RES+'/textures/wall_normal.jpg',(1/2.6,)*3,'Object',nstr=.12 if DESK else .8)
for l in list(b.inputs['Base Color'].links): t.links.remove(l)
cr=t.nodes.new('ShaderNodeMix'); cr.data_type='RGBA'
t.links.new(ramp(t,noise(t,1.3,mapping(t,(1,1,1),'Object'),9),.35,.65),cr.inputs[0])
cr.inputs[6].default_value=(*lin((.80,.69,.55) if DESK else (.86,.80,.70)),1); cr.inputs[7].default_value=(*lin((.83,.725,.59) if DESK else (.89,.835,.745)),1)
t.links.new(cr.outputs[2],b.inputs['Base Color']); b.inputs['Specular IOR Level'].default_value=.25
X0,X1,Y1,Z1=-3.3,4.3,3.0,7.3
def wallbox(n,lo,hi): return box(n,lo,hi,wall)
w=box('back',(X0-.2,0,-.2),(X1+.2,Y1,0),wall)
# texture mapped on x/height
wm=wall.node_tree
for n in wm.nodes:
    if n.type=='MAPPING' and abs(n.inputs['Scale'].default_value[0]-1/2.6)<1e-4: n.inputs['Rotation'].default_value=(math.pi/2,0,0)
wz0,wz1,wy0,wy1=.85,3.7,.95,2.75
box('l1',(X0-.2,0,0),(X0,Y1,wz0),wall); box('l2',(X0-.2,0,wz1),(X0,Y1,Z1),wall)
box('l3',(X0-.2,0,wz0),(X0,wy0,wz1),wall); box('l4',(X0-.2,wy1,wz0),(X0,Y1,wz1),wall)
box('r',(X1,0,0),(X1+.2,Y1,Z1),wall); box('f',(X0-.2,0,Z1),(X1+.2,Y1,Z1+.2),wall)
ceil,_,cb=mat('ceil'); cb.inputs['Base Color'].default_value=(.75,.72,.67,1); cb.inputs['Roughness'].default_value=.9
roof=box('ceil',(X0-.2,Y1,-.2),(X1+.2,Y1+.2,Z1+.2),ceil)
floor,t,b=pbr('floor',TEX+'/oak_wood_planks_Diffuse.jpg',TEX+'/oak_wood_planks_Rough.jpg',TEX+'/oak_wood_planks_nor_gl.jpg',(1/1.9,)*3,'Object',tint=(.80,.70,.58),nstr=1.3,rmul=.85,radd=.05,sat=.72,val=.85)
b.inputs['Coat Weight'].default_value=.12; b.inputs['Coat Roughness'].default_value=.25
box('floor',(X0-.2,-.1,-.2),(X1+.2,0,Z1+.2),floor)
paint,_,b=mat('paint'); b.inputs['Base Color'].default_value=(*lin((.88,.85,.79)),1); b.inputs['Roughness'].default_value=.35
box('skirt',(X0,0,0),(X1,.095,.016),paint,.004)
fr,_,b=mat('winframe'); b.inputs['Base Color'].default_value=(.7,.68,.64,1)
for z in (wz0,(wz0+wz1)/2,wz1): box('wf',(X0-.14,wy0,z-.03),(X0-.09,wy1,z+.03),fr)
slat,_,b=mat('slat'); b.inputs['Base Color'].default_value=(*lin((.80,.72,.60)),1); b.inputs['Roughness'].default_value=.5
y=wy0
while y<wy1:
    o=box('slat',(X0-.03,y-.0015,wz0),(X0+.03,y+.0015,wz1),slat); o.location=P(X0-.03,y,(wz0+wz1)/2); o.rotation_euler=(0,math.radians(28),0); y+=.082
# ---------- import models
def place(objs,pos,turn,s=1):
    e=bpy.data.objects.new('place',None); col.objects.link(e)
    for o in objs:
        if o.parent is None: o.parent=e
    e.location=P(*pos); e.rotation_euler=(0,0,math.radians(turn)); e.scale=(s,)*3; return e
def usd(name,pos,turn=0,s=1):
    old=set(bpy.data.objects); bpy.ops.wm.usd_import(filepath=f'{RES}/{name}.usdz')
    new=[o for o in bpy.data.objects if o not in old]; place(new,pos,turn,s); return new
models={}; frames=[]
def usdfile(path,o):
    old=set(bpy.data.objects); bpy.ops.wm.usd_import(filepath=path)
    new=[x for x in bpy.data.objects if x not in old]; place(new,o['position'],math.degrees(o['rotationY']),o['scale']); return new
for o in cfg['objects']:
    if not o.get('path'): continue
    new=usdfile(os.path.join(RES,o['path']),o); models.setdefault(o['assetID'],[]).append(new)
    if o.get('frame'): frames.append((o['frame'],new))
def of(*ids): return [x for i in ids for l in models.get(i,[]) for x in l]
bust=of('marble_bust_01'); plant=of('potted_plant_01'); cab=of('modern_wooden_cabinet')
where={o['assetID']:o for o in cfg['objects'] if not o.get('path')}
def tweak(objs,fn):
    done=set()
    for o in objs:
        for s in getattr(o,'material_slots',[]):
            m=s.material
            if m and m.name not in done and m.use_nodes:
                done.add(m.name)
                b=next((n for n in m.node_tree.nodes if n.type=='BSDF_PRINCIPLED'),None)
                if b: fn(m,m.node_tree,b)
def leaf(m,t,b):
    if 'pot' in m.name.lower() and 'leaf' not in m.name.lower(): pass
def unlink(t,b,k,v):
    for l in list(b.inputs[k].links): t.links.remove(l)
    b.inputs[k].default_value=v
def marble(m,t,b):
    unlink(t,b,'Metallic',0); b.inputs['Subsurface Weight'].default_value=.25; b.inputs['Subsurface Radius'].default_value=(.012,.010,.008); b.inputs['Subsurface Scale'].default_value=1
    unlink(t,b,'Roughness',.36)
def dull(m,t,b):
    unlink(t,b,'Metallic',0)
    if 'pot' in m.name.split('01_')[-1]: unlink(t,b,'Roughness',.62)
    else:
        unlink(t,b,'Roughness',.42); b.inputs['Subsurface Weight'].default_value=.35; b.inputs['Subsurface Radius'].default_value=(.003,.006,.001); b.inputs['Subsurface Scale'].default_value=1
tweak(bust,marble); tweak(plant,dull); 
# ---------- covers
def save(name,im):
    h,w_=im.shape[:2]; I=bpy.data.images.new(name,w_,h); px=np.ones((h,w_,4),np.float32); px[...,:3]=im; I.pixels.foreach_set(px.ravel()); I.pack(); return I
card,_,b=mat('card'); b.inputs['Base Color'].default_value=(*lin((.80,.77,.71)),1); b.inputs['Roughness'].default_value=.8
walnut,t,b=pbr('walnut',TEX+'/walnut_veneer_Diffuse.jpg',TEX+'/walnut_veneer_Rough.jpg',TEX+'/walnut_veneer_nor_gl.jpg',(.6,.6,.6),'UV',tint=(.42,.31,.24),nstr=.5,rmul=.8,rot=math.pi/2)
walnutO,_,_=pbr('walnutO',TEX+'/walnut_veneer_Diffuse.jpg',TEX+'/walnut_veneer_Rough.jpg',TEX+'/walnut_veneer_nor_gl.jpg',(1.2,1.2,1.2),'Object',tint=(.40,.30,.23),nstr=.5,rmul=.75)
blank=[]
def blankmat(rough):
    m,t,b=mat('blank'); blank.append(b.inputs['Base Color']); b.inputs['Base Color'].default_value=(0,0,0,1)
    if rough: b.inputs['Roughness'].default_value=rough
    else:
        v=mapping(t,(1,1,1),'UV'); t.links.new(ramp(t,noise(t,6,v,9),.3,.7,.30,.48),b.inputs['Roughness'])
        bp=t.nodes.new('ShaderNodeBump'); bp.inputs['Strength'].default_value=.12; bp.inputs['Distance'].default_value=.004; t.links.new(noise(t,3,v,3),bp.inputs['Height']); t.links.new(bp.outputs[0],b.inputs['Normal'])
    return m
quads=[]
def stand(names,o):
    pos,turn=o['position'],math.degrees(o['rotationY']); images=names; ST=.040 if len(names)>1 else .03
    n=len(images); ex=n-1; objs=[]; lean=math.radians(9)
    sx,sz=(.345 if DESK else .21)+ex*ST,.058+ex*.015
    b_=box('block',(-sx/2,0,-sz/2),(sx/2,.024,sz/2),walnutO,.003); objs.append(b_)
    for i,I in enumerate(images):
        off=i-ex/2; e=bpy.data.objects.new('lean',None); col.objects.link(e); e.location=P(off*ST,.011,.012-off*.015); e.rotation_euler=(-lean,0,math.radians([0,.6,-.5,.4][i%4]))
        s=.315; o=box('sleeve',(-s/2,0,-.0018),(s/2,s,.0018),card,.0007); o.parent=e
        me=bpy.data.meshes.new('q'); q=.0002+.0018
        me.from_pydata([P(-s/2+.0006,.0006,q),P(s/2-.0006,.0006,q),P(s/2-.0006,s-.0006,q),P(-s/2+.0006,s-.0006,q)],[],[(0,1,2,3)])
        uv=me.uv_layers.new(); 
        for k,c in enumerate(((0,0),(1,0),(1,1),(0,1))): uv.data[k].uv=c
        f=bpy.data.objects.new('cover',me); col.objects.link(f); me.materials.append(blankmat(0)); quads.append((I,f)); f.parent=e; objs.append(e)
    place(objs,pos,turn)
def pile(names,o):
    """Covers lying on each other, the first one on top."""
    objs=[]; n=len(names); s=.315; T=.0036
    for i,I in enumerate(names):
        dx,dz,turn=PILE[i%len(PILE)]; e=bpy.data.objects.new('flat',None); col.objects.link(e); e.location=P(dx,(n-1-i)*T,dz); e.rotation_euler=(0,0,math.radians(turn)); objs.append(e)
        b_=box('sleeve',(-s/2,.0001,-s/2),(s/2,T,s/2),card,.0007); b_.parent=e
        me=bpy.data.meshes.new('q'); q=T+.0002; h=s/2-.0006
        me.from_pydata([P(-h,q,h),P(h,q,h),P(h,q,-h),P(-h,q,-h)],[],[(0,1,2,3)]); uv=me.uv_layers.new()
        for k,c in enumerate(((0,0),(1,0),(1,1),(0,1))): uv.data[k].uv=c
        f=bpy.data.objects.new('cover',me); col.objects.link(f); me.materials.append(blankmat(0)); f.parent=e; quads.append((I,f)); under[I]=(f'pile{id(o)}',i)
    place(objs,o['position'],math.degrees(o['rotationY']),o['scale'])
under={}; PILE=((0,0,-7),(-.028,-.012,4),(.030,-.020,-15),(-.012,.022,11))
if 'faceb.sleeves.pile' in where: pile(['next','stack0','stack1','stack2'],where['faceb.sleeves.pile'])
for k,names in (('previous',['previous']),('current',['current']),('next',['next']),('recent',[f'stack{i}' for i in range(cfg.get('stack',6))])):
    if 'faceb.sleeve%s.%s'%('s' if k=='recent' else '',k) in where: stand(names,where['faceb.sleeve%s.%s'%('s' if k=='recent' else '',k)])
# ---------- frame picture + glass
from bpy_extras import image_utils
gm=bpy.data.materials.new('glass'); gm.use_nodes=True; t=gm.node_tree; t.nodes.clear()
tr=t.nodes.new('ShaderNodeBsdfTransparent'); gl=t.nodes.new('ShaderNodeBsdfGlossy'); gl.inputs['Roughness'].default_value=.02
fz=t.nodes.new('ShaderNodeFresnel'); fz.inputs[0].default_value=1.45; mx=t.nodes.new('ShaderNodeMixShader'); ou=t.nodes.new('ShaderNodeOutputMaterial')
t.links.new(fz.outputs[0],mx.inputs[0]); t.links.new(tr.outputs[0],mx.inputs[1]); t.links.new(gl.outputs[0],mx.inputs[2]); t.links.new(mx.outputs[0],ou.inputs[0])
def clearglass():
    """Bends the view, but lets the light of the bulb through: caustics are off."""
    m=bpy.data.materials.new('clear'); m.use_nodes=True; t=m.node_tree; t.nodes.clear()
    g=t.nodes.new('ShaderNodeBsdfGlass'); g.inputs['Roughness'].default_value=.01; g.inputs['IOR'].default_value=1.12
    c_=t.nodes.new('ShaderNodeBsdfTransparent'); gl_=t.nodes.new('ShaderNodeBsdfGlossy'); gl_.inputs['Roughness'].default_value=.05
    f=t.nodes.new('ShaderNodeFresnel'); f.inputs[0].default_value=1.45; m1=t.nodes.new('ShaderNodeMixShader'); m2=t.nodes.new('ShaderNodeMixShader')
    p_=t.nodes.new('ShaderNodeLightPath'); o_=t.nodes.new('ShaderNodeOutputMaterial'); L=t.links.new
    L(f.outputs[0],m1.inputs[0]); L(g.outputs[0],m1.inputs[1]); L(gl_.outputs[0],m1.inputs[2])
    L(mathn(t,'MAXIMUM',p_.outputs['Is Shadow Ray'],p_.outputs['Is Diffuse Ray']),m2.inputs[0]); L(m1.outputs[0],m2.inputs[1]); L(c_.outputs[0],m2.inputs[2]); L(m2.outputs[0],o_.inputs[0]); return m
clear=clearglass(); GLASS_BULB,GLOW=cfg.get('glassBulb',90),cfg.get('glow',5)
def corners(o):
    """World corners of a flat picture, bottom left first then anticlockwise: where its texture coordinates are 0 or 1."""
    me=o.data; P3=np.array([o.matrix_world@v.co for v in me.vertices]); uv_=me.uv_layers.active
    if uv_:
        T=np.array([uv_.data[l.index].uv for l in me.loops]); V3=P3[[l.vertex_index for l in me.loops]]
        k=np.linalg.lstsq(np.c_[np.ones(len(T)),T],V3,rcond=None)[0]
        if np.linalg.norm(np.cross(k[1],k[2]))>1e-6: return [Vector(k[0]+u*k[1]+v*k[2]) for u,v in ((0,0),(1,0),(1,1),(0,1))]
    lo,hi=P3.min(0),P3.max(0); y=lo[1]; return [Vector((lo[0],y,lo[2])),Vector((hi[0],y,lo[2])),Vector((hi[0],y,hi[2])),Vector((lo[0],y,hi[2]))]
bpy.context.view_layer.update()
pictures=[]
for name,objs in frames:
    for o in objs:
        if o.type!='MESH' or not o.name.lower().startswith('photo'): continue
        o.data=o.data.copy(); o.data.materials.clear(); o.data.materials.append(blankmat(0)); pictures.append((name,corners(o)))
        g=o.copy(); g.data=o.data.copy(); col.objects.link(g); g.data.materials.clear(); g.data.materials.append(gm); g.matrix_world=Matrix.Translation((0,-.004,0))@o.matrix_world
# ---------- turntable
old=set(bpy.data.objects); bpy.ops.wm.obj_import(filepath=GEO+'/turntable.obj'); tt=[o for o in bpy.data.objects if o not in old]
for o in tt: o.data.transform(o.matrix_world); o.matrix_world=Matrix.Identity(4)
def metal(name,c,r,an=0,radial=False):
    m,t,b=mat(name); b.inputs['Metallic'].default_value=1; b.inputs['Base Color'].default_value=(*lin(c),1)
    t.links.new(ramp(t,noise(t,60,mapping(t,(1,1,1),'Object'),6),.3,.7,max(.02,r-.05),r+.06),b.inputs['Roughness'])
    if an:
        b.inputs['Anisotropic'].default_value=an; tg=t.nodes.new('ShaderNodeTangent'); tg.direction_type='RADIAL'; tg.axis='Z'; t.links.new(tg.outputs[0],b.inputs['Tangent'])
    return m
SP=(-.055,0)
def vinyl():
    m,t,b=mat('vinyl'); b.inputs['Base Color'].default_value=(.003,.003,.0035,1); b.inputs['Specular IOR Level'].default_value=.22
    c=t.nodes.new('ShaderNodeTexCoord'); s=t.nodes.new('ShaderNodeSeparateXYZ'); t.links.new(c.outputs['Object'],s.inputs[0])
    r=mathn(t,'SQRT',mathn(t,'ADD',mathn(t,'POWER',s.outputs[0],2),mathn(t,'POWER',s.outputs[1],2)),0)
    cmb=t.nodes.new('ShaderNodeCombineXYZ'); t.links.new(r,cmb.inputs[0])
    band=noise(t,900,cmb.outputs[0],3); wide=noise(t,120,cmb.outputs[0],2)
    rough=mathn(t,'ADD',ramp(t,band,.3,.7,.10,.22),ramp(t,wide,.3,.7,-.03,.07))
    gap=None
    for g in (.1262,.1105,.0921,.0764):
        k=ramp(t,mathn(t,'ABSOLUTE',mathn(t,'SUBTRACT',r,g),0),.0003,.0008,0,1); gap=k if gap is None else mathn(t,'MULTIPLY',gap,k)
    t.links.new(mathn(t,'MULTIPLY',rough,mathn(t,'ADD',mathn(t,'MULTIPLY',gap,.6),.4)),b.inputs['Roughness'])
    b.inputs['Anisotropic'].default_value=.55
    tg=t.nodes.new('ShaderNodeTangent'); tg.direction_type='RADIAL'; tg.axis='Z'; t.links.new(tg.outputs[0],b.inputs['Tangent'])
    wv=mathn(t,'SINE',mathn(t,'MULTIPLY',r,2*math.pi/.0005),0); h=mathn(t,'ADD',mathn(t,'MULTIPLY',wv,.15),mathn(t,'MULTIPLY',gap,.8))
    bp=t.nodes.new('ShaderNodeBump'); bp.inputs['Strength'].default_value=.05; bp.inputs['Distance'].default_value=.0002; t.links.new(h,bp.inputs['Height']); t.links.new(bp.outputs[0],b.inputs['Normal'])
    return m
def plastic(name,c,r):
    m,t,b=mat(name); b.inputs['Base Color'].default_value=(*lin(c),1); b.inputs['Roughness'].default_value=r; return m
cache={}
def matfor(n,o):
    if n.startswith('vinyl'): return vinyl()
    if n.startswith('unlit'): return None
    if n.startswith('turned'): return metal('turned',(.9,.9,.9),.24,.75)
    if '_0.860_' in n: return metal('satin',(.86,.86,.87),.28)
    if '_0.930_' in n: return metal('chrome',(.93,.93,.94),.07)
    if '_0.130_' in n: return metal('blk',(.13,.13,.135),.38)
    if '_0.800_' in n: return plastic('amber',(.8,.4,.1),.3)
    if '_1.000_0.620' in n:
        m=plastic('led',(1,.6,.25),.3); b=m.node_tree.nodes['Principled BSDF']; b.inputs['Emission Color'].default_value=(1,.35,.08,1); b.inputs['Emission Strength'].default_value=4; return m
    if n.startswith('tex'):
        if 'm1.0' in n: return metal('chrome',(.93,.93,.94),.07)
        if 'r0.55' in n: return blankmat(.5)
        if 'r0.45' in n: return plastic('dial',(.05,.05,.05),.4)
        return walnut
    c=tuple(float(v) for v in n[1:].split('_')[:3]); return plastic(n,c,float(n.split('_r')[-1]))
deck=plastic('deck',(.80,.765,.70),.34)
for o in tt:
    n=o.data.materials[0].name.split('.0')[0] if False else o.data.materials[0].name
    if n not in cache: cache[n]=matfor(n,o)
    if cache[n] is None: o.hide_render=True; continue
    o.data.materials[0]=deck if DESK and o.name.startswith('plinth_745') else cache[n]
    # radial tangents need an origin on the axis
    if n.startswith(('vinyl','turned')):
        co=[v.co for v in o.data.vertices]; cx=(min(c.x for c in co)+max(c.x for c in co))/2; cy=(min(c.y for c in co)+max(c.y for c in co))/2
        for v in o.data.vertices: v.co.x-=cx; v.co.y-=cy
        M=o.matrix_world.copy(); o.location=o.location+M.to_3x3()@Vector((cx,cy,0)) 
TT=where['faceb.turntable']; root=place(tt,TT['position'],math.degrees(TT['rotationY']),TT['scale'])
# OBJ is imported with a 90 degree object rotation: bake it so object space is Z up

# ---------- arm
PIV=Vector((.158,.100,.1455)); L=.25; D=math.hypot(.213,.100); SY=math.atan2(-.055-.158,.100)
def yaw(r): return SY+math.acos(max(-1,min(1,(L*L+D*D-r*r)/(2*L*D))))
bpy.context.view_layer.update()  # matrix_local is stale until then
arm=[o for o in tt if o.name.startswith(('tonearm','headshell'))]
Y0=yaw(cfg.get('dumpRadius',.1159)); rest_loc={o.name:o.matrix_local.copy() for o in arm}
def pose(y,lift):
    M=Matrix.Translation(PIV)@Matrix.Rotation(y,4,'Z')@Matrix.Rotation(-lift*math.radians(4.2),4,'X')@Matrix.Rotation(-Y0,4,'Z')@Matrix.Translation(-PIV)
    for o in arm: o.matrix_local=M@rest_loc[o.name]
NL,NR=cfg.get('lowered',24),cfg.get('raised',16)
yend=yaw(.060); ystart=yaw(.146)
states=[('rest',0.0,.4)]+[(f'low{i:02d}',yaw(.146-.086*i/(NL-1)),0.0) for i in range(NL)]+[(f'up{i:02d}',yend*i/(NR-1),1.0) for i in range(NR)]
# ---------- lights
sc.render.engine='CYCLES'; world=bpy.data.worlds.new('w'); sc.world=world; world.use_nodes=True
bg=next(n for n in world.node_tree.nodes if n.type=='BACKGROUND')
lights={'day':[],'night':[],'lamp':[]}
def area(group,pos,look,size,energy,color):
    l=bpy.data.lights.new('a','AREA'); l.shape='RECTANGLE'; l.size,l.size_y=size; l.energy=energy; l.color=color
    o=bpy.data.objects.new('a',l); col.objects.link(o); o.location=P(*pos); o.rotation_euler=(P(*look)-P(*pos)).to_track_quat('-Z','Y').to_euler(); o.visible_camera=False; lights[group].append(o)
s_=bpy.data.lights.new('sun','SUN'); s_.energy=20; s_.angle=math.radians(.6); s_.color=(1,.80,.58); o=bpy.data.objects.new('sun',s_); col.objects.link(o); lights['day'].append(o)
o.rotation_euler=(-P(-1.3,.42,.80)).to_track_quat('-Z','Y').to_euler()
area('day',(1.2,1.7,7.2),(0,1.2,0),(3.2,1.7),75,(1,.93,.84)); area('day',(X0+.10,1.85,2.3),(1,.9,1.2),(1.8,2.7),55,(.80,.90,1))
area('night',(X0+.10,1.85,2.3),(1,.9,1.2),(1.8,2.7),5,(.45,.60,1)); area('night',(3.6,1.5,4.6),(.9,.9,.2),(.5,.5),26,(1,.60,.32)); area('night',(0,2.6,5.5),(0,.8,0),(3,2),7,(1,.70,.45))
if DESK: area('night',(-.7,2.3,2.7),(0,.74,.3),(1.4,1.0),cfg.get('fill',14),(1,.68,.42))  # keeps the covers readable
ems=[]
def emit(o,strength):
    em,t,b=mat('em'); b.inputs['Emission Color'].default_value=(1,.56,.24,1); ems.append((b.inputs['Emission Strength'],strength)); o.data.materials.clear(); o.data.materials.append(em)
mine=set(of('glass_lamp','backlit_frame'))
for o in bpy.data.objects:
    if o.type!='MESH': continue
    n=o.name.lower()
    if n.startswith('bulb'): emit(o,GLASS_BULB if o in mine else 1500)
    elif n.startswith('glow'): emit(o,GLOW)
    elif n.startswith('glass') and o in mine: o.data.materials.clear(); o.data.materials.append(clear)
SKY={'day':((.55,.72,1,1),3.2),'night':((.10,.16,.35,1),.05),'lamp':((0,0,0,1),0)}
def light(name):
    for k,l in lights.items():
        for o in l: o.hide_render=k!=name
    for e,v in ems: e.default_value=v if name=='lamp' else 0
    bg.inputs[0].default_value,bg.inputs[1].default_value=SKY[name]
    if 'led' in bpy.data.materials: pass
def paint(v):
    for b in blank: b.default_value=(v,v,v,1)
LIGHTS=cfg.get('lights',['day','night','lamp'])
# ---------- render set-up
pr=bpy.context.preferences.addons['cycles'].preferences; pr.compute_device_type='METAL'; pr.get_devices()
for d in pr.devices: d.use=d.type=='METAL'
c=sc.cycles; c.device='GPU'; c.use_denoising=True; c.denoiser='OPENIMAGEDENOISE'; c.max_bounces=10; c.diffuse_bounces=6; c.sample_clamp_indirect=8; c.caustics_reflective=False; c.caustics_refractive=False; c.use_adaptive_sampling=True
try: c.denoising_use_gpu=True
except Exception: pass
r=sc.render; r.use_persistent_data=True; r.resolution_x=W; r.resolution_y=round(W/ASPECT); H=r.resolution_y
f=r.image_settings; f.file_format='OPEN_EXR'; f.color_depth='16'; f.color_mode='RGB'; f.exr_codec='PIZ'
def shoot(path,spp,crop=None):
    c.samples=spp; r.use_border=r.use_crop_to_border=crop is not None
    if crop:
        x0,y0,x1,y1=crop; r.border_min_x,r.border_max_x=(x0+.5)/W,(x1+.5)/W; r.border_min_y,r.border_max_y=(H-y1+.5)/H,(H-y0+.5)/H  # half a pixel: it truncates
    r.filepath=path; bpy.ops.render.render(write_still=True)
def pixels(path):
    i=bpy.data.images.load(path); w_,h_=i.size; p=np.empty(w_*h_*4,np.float32); i.pixels.foreach_get(p); bpy.data.images.remove(i); return p.reshape(h_,w_,4)
def write(path,g):
    g=np.ascontiguousarray(g,dtype=np.float32); g[...,3]=1
    i=bpy.data.images.new('g',g.shape[1],g.shape[0],float_buffer=True,alpha=False); i.colorspace_settings.name='Linear Rec.709'; i.pixels.foreach_set(g.ravel()); t=path+'.tmp.exr'; i.save_render(t,scene=sc); os.replace(t,path); bpy.data.images.remove(i)  # never a half-written image: it would be kept
def pair(stem,spp,crop=None):
    t0=stem+'.tmp0.exr'; t1=stem+'.tmp1.exr'; f.exr_codec='ZIP'
    paint(0); shoot(t0,spp,crop); paint(.8); shoot(t1,spp,crop); f.exr_codec='PIZ'
    A,B=pixels(t0),pixels(t1); os.remove(t0); os.remove(t1); return A,np.clip((B-A)/.8,0,None)
def coarse(v,ref):
    """Rounds to about 1 % of what the pixel shows, so that the file compresses well."""
    step=2.0**np.floor(np.log2(np.abs(ref[...,:3]).max(-1)/100+1e-5))[...,None]; return np.round(v/step)*step
def visible(g,A):
    """Removes the noise: light from the covers that nobody can see on top of the room."""
    k=np.clip((g[...,:3].max(-1)/(A[...,:3].max(-1)+.002)-.004)/.008,0,1); return g*k[...,None]
def layers(stem,spp):
    pose(yaw(.105),0); _,g=pair(stem,spp)  # covers get the shadow of an arm that plays
    pose(0,.4); paint(0); t=stem+'.tmp.exr'; shoot(t,spp); A=pixels(t); os.remove(t)
    write(stem+'.base.exr',A); write(stem+'.gain.exr',visible(g,A))
def armlayers(stem,spp,crop,ref,ell,base):
    """Only what the arm changes, compared with `base`, and the light on the record label.
    `ref` has the arm on its rest and as few samples as here: it tells where the arm matters."""
    A,g=pair(stem,spp,crop); assert A.shape[:2]==(crop[3]-crop[1],crop[2]-crop[0]),A.shape
    if ref is None: ref=A
    d=A-ref; rel=np.abs(d[...,:3]).max(-1)/(ref[...,:3].max(-1)+.004); k=np.clip((rel-.02)/.04,0,1)
    kk=k.copy()
    for ax_ in (0,1):
        for s_ in (1,2): kk=np.maximum(kk,np.maximum(np.roll(k,s_,ax_),np.roll(k,-s_,ax_)))
    write(stem+'.delta.exr',coarse((A-base)*kk[...,None],np.minimum(A,base)))
    x0,y0,x1,y1=ell; h_=g.shape[0]; l_=g[h_-y1:h_-y0,x0:x1].copy(); write(stem+'.label.exr',coarse(l_,l_)); return ref
def reach(start):
    """Rectangle of everything the arm changes, shadows included: small renders at a few positions against the rest."""
    small=OUT+'/probe.tmp.exr'; box=list(start); r.resolution_percentage=25; paint(0)
    for l in LIGHTS:
        light(l); shots=[]
        for n in ('rest','low00',f'low{NL-1:02d}','up00',f'up{NR//2:02d}',f'up{NR-1:02d}'):
            _,y,lift=next(q for q in states if q[0]==n); pose(y,lift); shoot(small,48); shots.append(pixels(small)[::-1,:,:3].max(-1))
        for a in shots[1:]:
            m=np.abs(a-shots[0])/(shots[0]+.004)>.06
            m=m[1:-1,1:-1]&m[:-2,1:-1]&m[2:,1:-1]&m[1:-1,:-2]&m[1:-1,2:]
            near=np.zeros_like(m); near[start[1]//4:start[3]//4,start[0]//4:start[2]//4]=True; near&=m  # what touches the turntable: the rest is noise
            while True:
                grown=near.copy()
                for ax_ in (0,1):
                    for s_ in (1,2,3): grown|=np.roll(near,s_,ax_)|np.roll(near,-s_,ax_)
                grown&=m
                if grown.sum()==near.sum(): break
                near=grown
            ys,xs=np.nonzero(near)
            if len(xs): print('REACH',l,xs.min()*4,ys.min()*4,xs.max()*4,ys.max()*4,flush=True); box=[min(box[0],xs.min()*4-12),min(box[1],ys.min()*4-12),max(box[2],xs.max()*4+24),max(box[3],ys.max()*4+24)]
    r.resolution_percentage=100; os.remove(small); return [int(max(0,box[0])),int(max(0,box[1])),int(min(W,box[2])),int(min(H,box[3]))]
from bpy_extras.object_utils import world_to_camera_view as wcv
def uv(p): v=wcv(sc,cam,p); return (v.x*W,(1-v.y)*H)
def homog(src,dst):
    A=[];b=[]
    for (x,y),(u,v) in zip(src,dst): A+=[[x,y,1,0,0,0,-u*x,-u*y],[0,0,0,x,y,1,-v*x,-v*y]]; b+=[u,v]
    return list(np.linalg.solve(np.array(A,float),np.array(b,float)))+[1.0]
def bounds(objs):
    pts=[uv(o.matrix_world@Vector(k)) for o in objs if o.type=='MESH' for k in o.bound_box]
    x,y=zip(*pts); return [min(x),min(y),max(x),max(y)]
def lampbounds():
    """The rectangle of one lamp, the first whose middle is in the picture."""
    all_=[bounds([o for o in l if not o.name.lower().startswith('cable')]) for i in ('desk_lamp_arm_01','vintage_oil_lamp','glass_lamp') for l in models.get(i,[])]
    return next((b for b in all_ if 0<b[0]+b[2]<2*W and 0<b[1]+b[3]<2*H),all_[0] if all_ else None)
cd=bpy.data.cameras.new('c'); cam=bpy.data.objects.new('c',cd); col.objects.link(cam); sc.camera=cam
R=Matrix(((1,0,0),(0,0,-1),(0,1,0))); cd.sensor_fit='VERTICAL'; cd.sensor_height=24
info={'width':W,'height':H,'lowered':NL,'raised':NR,'views':{}}
ip=OUT+'/scene.json'
if os.path.exists(ip): info=json.load(open(ip))
only=cfg.get('views') or list(cfg['cameras'])
for name in only:
    p,q,fov=cfg['cameras'][name]; cam.matrix_world=Matrix.Translation(P(*p))@(R@Quaternion((q[3],q[0],q[1],q[2])).to_matrix()).to_4x4()
    roof.visible_camera=p[1]<Y1  # a camera above the ceiling looks through it, and the light stays the same
    cd.lens=12/math.tan(math.radians(fov/2)); cd.dof.use_dof=True; foc=Vector(TT['position'])
    cd.dof.focus_distance=(P(foc.x,foc.y+.12,foc.z+.1)-P(*p)).length; cd.dof.aperture_fstop={'wide':9,'mid':6.3,'close':5,'television':9,'near':9}.get(name,6.3)
    pose(0,.4); bpy.context.view_layer.update()
    b=bounds(tt); m=(b[2]-b[0])*.12; crop=[max(0,int(b[0]-m)),max(0,int(b[1]-m)),min(W,int(b[2]+m*1.6)),min(H,int(b[3]+m*.6))]
    known=info['views'].get(name)  # a continued run keeps its rectangle: the images already made have its size
    crop=known['crop'] if known else reach(crop); print('CROP',name,crop,flush=True)
    # label plane, 0.1 m square centred on the spindle
    M=root.matrix_world; lc=[M@Vector((-.055+x,y,.12625)) for x,y in ((-.05,-.05),(.05,-.05),(.05,.05),(-.05,.05))]
    lx,ly=zip(*[uv(k) for k in lc]); ell=[max(0,int(min(lx))-4-crop[0]),max(0,int(min(ly))-4-crop[1]),min(crop[2],int(max(lx))+5)-crop[0],min(crop[3],int(max(ly))+5)-crop[1]]
    V={'labelRect':[ell[0]+crop[0],ell[1]+crop[1],ell[2]+crop[0],ell[3]+crop[1]],'crop':crop,'label':homog([uv(k) for k in lc],[(0,1),(1,1),(1,0),(0,0)]),'quads':[]}
    eye=cam.matrix_world.translation; Q=[]
    for k,o in quads:
        w4=[o.matrix_world@v.co for v in o.data.vertices]; Q.append((sum((v-eye).length for v in w4),k,1,[uv(v) for v in w4]))
    ahead=lambda v: (cam.matrix_world.inverted()@v).z<-.05
    for k,w4 in pictures:
        if all(map(ahead,w4)): Q.append((sum((v-eye).length for v in w4),k,(w4[1]-w4[0]).length/max(1e-6,(w4[3]-w4[0]).length),[uv(v) for v in w4]))
    first={}  # the covers of a pile stay together, from top to bottom
    for d,k,*_ in Q:
        if k in under: first[under[k][0]]=min(d,first.get(under[k][0],d))
    Q=[((first[under[q[1]][0]],under[q[1]][1]) if q[1] in under else (q[0],0),*q[1:]) for q in Q]
    for _,k,asp,c4 in sorted(Q): V['quads'].append({'name':k,'aspect':asp,'h':homog(c4,[(0,1),(1,1),(1,0),(0,0)]),'corners':c4})
    V['turntable']=bounds(tt); V['lamp']=lampbounds()
    info['views'][name]=V
    with open(ip+'.tmp','w') as h: json.dump(info,h)
    os.replace(ip+'.tmp',ip)
    for l in LIGHTS:
        light(l); pose(0,.4)
        if not cfg.get('skipFull') and not os.path.exists(f'{OUT}/{name}-{l}.gain.exr'): layers(f'{OUT}/{name}-{l}',SPP)
        if not cfg.get('skipArm'):
            todo=[s for s in states[::cfg.get('every',1)] if not os.path.exists(f'{OUT}/{name}-{l}-{s[0]}.label.exr')]
            if not todo: print('KEPT',name,l,flush=True); continue
            if todo[0][0]!='rest': todo.insert(0,states[0])  # the others are compared with it
            ref=None; base=pixels(f'{OUT}/{name}-{l}.base.exr')[H-crop[3]:H-crop[1],crop[0]:crop[2]].copy()
            for (n,y,lift) in todo:
                pose(y,lift); ref=armlayers(f'{OUT}/{name}-{l}-{n}',ARMSPP,crop,ref,ell,base)
        print('PROGRESS',name,l,flush=True)
# ---------- tone curve: 48 cube over log2 exposure -12..+8
N=48; ax=2.0**(np.arange(N)/(N-1)*20-12); ax[0]=0
lut=np.ones((N,N*N,4),np.float32)
for b_ in range(N):
    lut[:,b_*N:(b_+1)*N,0]=ax[None,:]; lut[:,b_*N:(b_+1)*N,1]=ax[:,None]; lut[:,b_*N:(b_+1)*N,2]=ax[b_]
i=bpy.data.images.new('lut',N*N,N,float_buffer=True); i.colorspace_settings.name='Linear Rec.709'; i.pixels.foreach_set(lut[::1].ravel())
sc.view_settings.view_transform='AgX'; sc.view_settings.look='AgX - Medium High Contrast'; f.file_format='PNG'; f.color_depth='16'; f.color_mode='RGB'; i.save_render(OUT+'/tone.png',scene=sc)
print('DONE')
