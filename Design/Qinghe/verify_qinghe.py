import bpy, json, math
objs=bpy.data.objects
cameras=[x.name for x in objs if x.type=='CAMERA']
hair=[x for x in objs if x.type=='CURVE' and 'Strand groom ' in x.name]
strands=sum(len(x.data.splines) for x in hair)
assert set(cameras)=={'front','left','back','portrait','groom'} and strands>30000
assert len(bpy.data.images)==0 or all(x.source in {'GENERATED','VIEWER'} for x in bpy.data.images)
print('QA_JSON',json.dumps(dict(cameras=cameras,individual_hair_strands=strands,character_meshes=sum(x.type=='MESH' and x.name!='Studio floor' for x in objs),sculpt_vertices=len(objs['Continuous head, neck and upper chest sculpt'].data.vertices),armature=False,installed=False)))
