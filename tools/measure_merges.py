from pathlib import Path
import json,sys,statistics,os
os.environ['OPENBLAS_NUM_THREADS']='1'
from PIL import Image,ImageDraw,ImageFont
import numpy as np
def load(folder):return json.loads((folder/'cases.json').read_bytes())
src=Path(sys.argv[2])
before,after=load(Path(sys.argv[1])),load(src)
good=['same','forced','slope','slope_explicit','mirror','apart','order']
def distance(a,b):return np.linalg.norm(a-b,axis=-1)
def vertices(row,owner,color):
    return np.array([p for _,c,ps in row['quads'][owner] if c==color for p in ps])
def process(row):
    h=row['roads'][0]['id']
    checks=[]
    for rd in row['roads'][1:]:
        owner=rd['id']
        cut=rd['mouths'][0]
        edge=np.array(cut['edge'])
        fwd=np.array(cut['forward'])
        norm=np.array(cut['normal'])
        def selected(color,i,at):
            p=vertices(row,i,color)
            return p[np.abs((p-edge)@fwd-at)<.002]
        def join(color):
            a=selected(color,h,cut['open'])
            b=selected(color,owner,cut['open'])
            return float(distance(a[:,None],b).min()) if len(a)*len(b) else None
        # Measure actual nose corner mismatch in full 3D, allowing for
        # different profile normals at the shared point.
        p=selected('b9bcb6',h,cut['close'])
        q=selected('b9bcb6',owner,cut['close'])
        p=p[distance(p,edge+cut['close']*fwd)<2]
        caps=distance(p[:,None],q).min()
        corner=q[distance(q[:,None],p).min(axis=1).argmin()]
        ends=[]
        for i in (h,owner):
            rails=vertices(row,i,'728590')
            near=rails[distance(rails,corner)<1]
            assert len(near)==4
            setback=distance(near[:,[0,2]],corner[[0,2]])
            ends.append(dict(id=i,inset_min=setback.min(),inset_max=setback.max(),points=near.tolist()))
        beam={tuple(sorted(map(tuple,ps))) for _,c,ps in row['quads'][owner] if c=='8c9e9e'}
        actual=[b for b in row['beams'] if b['owner']==owner]
        assert actual and all(tuple(sorted(map(tuple,b['bottom']))) in beam for b in actual)
        # Project every clipped vertex onto the host strip normal. Use
        # the piecewise rim at this station on curved roads.
        def depths(p,lower):
            s=(p-edge)@fwd
            if cut.get('curved'):
                path=np.array(cut['bottom' if lower else 'line'])
                chain=(path-edge)@fwd
                i=np.clip(np.searchsorted(chain,s),1,len(path)-1)
                ratio=(s-chain[i-1])/(chain[i]-chain[i-1])
                rim=path[i-1]+ratio[:,None]*(path[i]-path[i-1])
            else:rim=edge-norm*1.05*lower
            return (p-rim)@norm
        measure={}
        for lower in [False,True]:
            p=np.array([x for b in actual if b['span']>=cut['last'] for x in b['bottom']]) if lower else vertices(row,owner,'414b55')
            if not lower:
                s=(p-edge)@fwd
                p=p[(s>=cut['open']-.01)&(s<=cut['close'])]
            ds=depths(p,lower)
            measure['bottom' if lower else 'surface']={'vertices':len(ds),'min_depth':ds.min(),'at_rim':int((abs(ds)<.001).sum())}
        checks.append(dict(owner=owner,start=cut['open'],nose=cut['close'],beam_count=len(actual),curb_m=caps,
            stripe_m=join('f5f2df'),shoulder_m=join('38414b'),rail_m=join('798c97'),
            rail_caps=ends,**measure))
    return checks
out={}
for k in good:
    r=after[k]
    out[k]=process(r)
    assert all(q['joint']['gap']<=.005 for q in r['steps'])
    assert all(m['verified'] and m['ok'] for p in r['paths'] for m in p['models'])
    print(k,[(float(m['stripe_m']),float(m['curb_m']),float(m['surface']['min_depth']),float(m['bottom']['min_depth'])) for m in out[k]])
    for m in out[k]:
        assert max(m[f] for f in ('curb_m','stripe_m','shoulder_m','rail_m'))<.005
        assert all(m[f]['min_depth']>-.005 and m[f]['at_rim']>0 for f in ('surface','bottom'))
        assert all(abs(e['inset_min']-.08)<.005 and abs(e['inset_max']-.22)<.005 for e in m['rail_caps'])
for k in ('same','slope'):
    assert before[k]['quads']==after[k]['legacy']['quads']
    assert after[k]['quads']==after['forced' if k=='same' else 'slope_explicit']['quads']
    print('legacy and explicit geometry verified',k)
    assert before[k]['roads'][0]==after[k]['roads'][0]
    for a,b in zip(before[k]['roads'][1:],after[k]['roads'][1:]):
        diff=np.abs(np.array(a['points'])-b['points'])
        assert not diff[:,[0,2]].any()
        print('max dy',k,a['id'],diff[:,1].max())
for field in ('prep_us','live_us'):
    v=[s[field] for k in good for s in after[k]['steps']]
    print(field,statistics.median(v),max(v))
(src/'rim.json').write_text(json.dumps(out,indent=2))
# Orthographic diagnostic projection. Draw layers separately. No depth buffer.
for scene in ['same','slope']:
    image=Image.new('RGB',(1800,1120),'#151e29')
    font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',24)
    cap=ImageDraw.Draw(image)
    origin=np.mean([s['joint']['pos'] for s in after[scene]['steps']],axis=0)
    u=np.array(after[scene]['steps'][0]['joint']['out_dir'])
    u[1]=0
    u=u/np.linalg.norm(u)
    v=np.cross(u,[0,1,0])
    for col,row in enumerate((before[scene],after[scene])):
        for line in range(2):
            tile=Image.new('RGB',(1760,950),'#263946')
            d=ImageDraw.Draw(tile)
            faces=[]
            for i,quads in row['quads'].items():
                for batch,c,points in quads:
                    p=np.array(points)-origin
                    x=p@u+16
                    z=p@v
                    if min(x)>29 or max(x)<-29 or min(z)>18 or max(z)<-18:continue
                    if line:x,z=.92*x-.38*z,(.38*x+.92*z)*.6-p[:,1]*.8
                    xy=list(map(tuple,np.column_stack((x,z))*31+[880,475]))
                    level=1 if batch==1 else (2 if batch==2 else (3 if c in ('dde0d9','798c97','b9bcb6','728590','566977') and p[:,1].max()>0 else 0))
                    faces.append((level,float(z.mean()),xy,'#'+c))
            for _,_,pts,c in sorted(faces,key=lambda f:f[:2]):
                d.polygon(pts[:3],fill=c)
                d.polygon([pts[0],pts[2],pts[3]],fill=c)
            image.paste(tile.resize((880,475),Image.Resampling.LANCZOS),(10+900*col,60+line*550))
            cap.text((20+900*col,18+550*line),('Frozen' if not col else 'Trimmed')+'    /    '+scene+'    /    '+('oblique' if line else 'plan')+'    /    mesh projection',font=font,fill='white')
    image.save(src/(scene+'.png'))
