# Adapted public-touch mesh checks from sibling_mouth and mouth_edges.
# Only measurable for these level, same-deck pairs. Overlap is signed-clip
# triangle intersection summed in plan view, not a curved-deck certificate.
import hashlib,json,argparse
from pathlib import Path
import numpy as np
def det(a,b):
    return a[0]*b[1]-a[1]*b[0]
def intersect(x,y):
    points=list(x)
    orientation=det(y[1]-y[0],y[2]-y[0])
    if abs(orientation)<1.e-12:return []
    for i,b in enumerate(y):
        if not points:break
        v=b-y[i-1]
        prev=points[-1]
        last=det(v,prev-b)*orientation
        out=[]
        for pt in points:
            now=det(v,pt-b)*orientation
            if (last<0)!=(now<0):out.append(prev+(pt-prev)*(last/(last-now)))
            if now>=0:out.append(pt)
            last,prev=now,pt
        points=out
    return points
def overlap(x,y):
    lo=y.min(axis=1)
    hi=y.max(axis=1)
    area=0
    pieces=[]
    for t in x:
        for u in y[((lo<=t.max(axis=0))&(hi>=t.min(axis=0))).all(axis=1)]:
            pts=intersect(t,u)
            if len(pts)<3:continue
            part=sum(abs(det(a-pts[0],b-pts[0]))/2 for a,b in zip(pts[1:],pts[2:]))
            area+=part
            if part>1e-9:pieces.append(np.array(pts))
    return float(area),pieces
def xz(x):
    return np.asarray(x,dtype=float)[...,[0,2]]
U=np.array([0.,1.,0.])
norm=np.linalg.norm
def mid(q):return q.mean(axis=0)
def surfaces(x,col):
    for rd,faces in x['quads'].items():
        for m,c,q in faces:
            if c in col:yield rd,c,np.array(q)
def strips(x):
    groups={}
    for i,c,q in surfaces(x,['38414b','f5f2df','dde0d9']):
        for j in range(4):
            end=q[[j-1,j]]
            for name,ink,width,h,offset in [('paint','f5f2df',.27,.045,.985),('border','38414b',.93,.018,.465),('curb','dde0d9',.30,.26,.15),('rail','dde0d9',.14,.8,.15)]:
                if c==ink and abs(norm(end[0]-end[1])-width)<.0007 and abs(end[0,1]-end[1,1])<1e-5:
                    groups.setdefault((i,name),[]).append(end)
    return {k:np.array(v) for k,v in groups.items()}
def edge(c,field):
    s=c[field]
    if 'line' not in c:return np.array(c['edge'])+s*np.array(c['forward'])-.045*U
    line=np.array(c['line'])
    v=(line-c['edge'])@c['forward']
    i=min(max(1,v.searchsorted(s)),len(v)-1)
    return line[i-1]+(line[i]-line[i-1])*(s-v[i-1])/(v[i]-v[i-1])-.045*U
def branch_axis(r,c,field):
    p=np.array(r['points'])
    n=np.cross(np.gradient(p,axis=0),U)
    n*=c['side']*(1 if field=='open' else -1)/norm(n,axis=1)[:,None]
    v=(p+n*2.8-c['edge'])@c['forward']-c[field]
    a,b=sorted([c['tip'],c['last']])
    j=min(range(a,b),key=lambda j:abs(v[j])+abs(v[j+1]))
    return n[j]+(n[j+1]-n[j])*(-v[j]/(v[j+1]-v[j]))
def nearest(ends,P,axis,off,h):
    aim=P-axis*off+h*U
    return ends[norm(ends.mean(axis=1)-aim,axis=1).argmin()]
def gap(a,b):return float(min(norm(a-p,axis=1).max() for p in (b,b[::-1])))
def lane(p,l):
    v=np.cross(np.gradient(p,axis=0),U)
    return p+l*v/norm(v,axis=1)[:,None]
def min_center(pts,path):
    v=path[1:]-path[:-1]
    diff=pts[:,None,:]-path[:-1]
    t=np.clip((diff*v).sum(axis=2)/(v*v).sum(axis=1),0,1)
    return norm(diff-t[:,:,None]*v,axis=2).min()
def depth(pts,road):
    tri=road[:,[[0,2,1],[0,3,2]],:].reshape(-1,3,3)
    a=tri[:,0];u=tri[:,1]-a;v=tri[:,2]-a
    den=u[:,0]*v[:,2]-v[:,0]*u[:,2]
    ok=abs(den)>1e-10
    a,u,v,den=a[ok],u[ok],v[ok],den[ok]
    d=pts[:,None,:]-a
    s=(d[:,:,0]*v[:,2]-d[:,:,2]*v[:,0])/den
    t=(u[:,0]*d[:,:,2]-u[:,2]*d[:,:,0])/den
    mask=(s>=-1e-5)&(t>=-1e-5)&(s+t<=1.00001)
    delta=d[:,:,1]-s*u[:,1]-t*v[:,1]
    valid=(s>1e-5)&(t>1e-5)&(s+t<.99999)
    return [len(pts),int((~mask.any(axis=1)).sum()),int((valid.sum(axis=1)>1).sum()),float(delta[mask].min()),float(delta[mask].max())]
def verify_fan(row,r,c,fan,host):
    tri=np.array([q for _,_,q in surfaces(row,['414b55'])])
    tri=tri[norm(tri.mean(axis=1)-edge(c,'close'),axis=1)<13]
    branch=np.array(r['points'])
    line=lane(np.array(host['points']),c['side']*(host['lanes']-1)*1.8)
    result={}
    for ink in ['38414b','f5f2df']:
        q=np.array([p for col,p in fan if col==ink])
        assert len(q)==2
        t=q[:,[[0,2,1],[0,3,2]],:].reshape(-1,3,3)
        t=t[np.abs(np.cross(t[:,1]-t[:,0],t[:,2]-t[:,0])[:,1])>1.e-8]
        pts=np.vstack([a+(b-a)*(i/16)+(d-a)*(j/16) for a,b,d in t for i in range(17) for j in range(17-i)])
        m=depth(pts,tri)
        result[ink]=dict(samples_missing_multiple_low_high=m,center_m=min(min_center(pts[:,::2],v[:,::2]) for v in [branch,line]),triangles=len(t))
        assert not m[1] and not m[2] and m[3]>.001 and m[4]<.07 and result[ink]['center_m']>1.225,(ink,result)
        assert len(t)==(2 if ink=='38414b' else 4)
        assert depth(pts,q)[2]==0
    return result
def report(label,x,reference,fix):
    groups=strips(x)
    out=[]
    for r in reference['roads']:
        i=r['id']
        for c in r.get('mouths',[]):
            j=c['host']
            host=next(h for h in reference['roads'] if h['id']==j)
            for field in ['open','close']:
                p=edge(c,field)
                n=branch_axis(r,c,field)
                h=np.array(c['normal'])
                t=dict(branch=i,host=j,side=c['side'],field=field,at=p.tolist(),split=c['start'])
                out.append(t)
                if fix and field=='close':
                    # The V fan shares one long edge on the branch batch.
                    # Find both shoulder triangles at the lip, then the
                    # two white stripes sharing a cross-edge at the bisector.
                    nearby=[(color,np.array(q)) for _,color,q in x['quads'][i] if color in ['38414b','f5f2df'] and norm(mid(np.array(q))-p)<7]
                    fan=[(col,q) for col,q in nearby if col=='38414b' and min(norm(q[a]-q[a-1]) for a in range(4))<1.e-5]
                    assert len(fan)==2,(label,len(fan))
                    tip=max(fan[0][1],key=lambda a:norm(a-p))
                    axis=(tip-p-.018*U)/.93
                    fan+=[(col,q) for col,q in nearby if col=='f5f2df' and min(norm(a-(p+.045*U+axis*1.12)) for a in q)<.001]
                    t['fan']=verify_fan(x,r,c,fan,host)
                    for owner in [j,i]:
                        ends=[q for rd,col,q in surfaces(x,['b9bcb6','728590']) if rd==owner and norm(mid(q)-p)<1]
                        assert len(ends)==2
                for name,off,y in [('paint',.985,.045),('border',.465,.018),('curb',.15,.26),('rail',.15,.8)]:
                    a=nearest(groups[j,name],p,h,off,y)
                    b=nearest(groups[i,name],p,n,off,y)
                    dist=norm(mid(a)-mid(b))
                    t[name]=dict(end_distance=dist,host=a.tolist(),branch=b.tolist(),edge_error=gap(a,b),
                      min_end_vertex=norm(a[:,None]-b,axis=2).min(),offset_along=[float((mid(v)-p)@c['forward']) for v in (a,b)])
                    if fix and field=='open':assert gap(a,b)<.001,(label,field,name,gap(a,b))
                    if fix and field=='close':
                        if name in ('paint','border'):
                            q=[v for col,v in fan if col==('38414b' if name=='border' else 'f5f2df')]
                            # Degenerate triangle's last point repeats. Use nonzero edges.
                            edges=[[v[[k-1,k]] for k in range(4)] for v in q]
                            e=max(min(gap(s,f) for ring in edges for f in ring) for s in (a,b))
                            shared=min(gap(s,f) for s in edges[0] for f in edges[1] if norm(s[0]-s[1])>.1 and norm(f[0]-f[1])>.1)
                            t[name]['joint_error']=max(e,shared)
                            assert max(e,shared)<.001,(label,field,name,e,shared)
                        elif name=='curb':assert t[name]['min_end_vertex']<.001
                        else:assert .12<t[name]['min_end_vertex']<.17

    return out

def surface(row,key):
    q=np.array([pts for k,ink,pts in row['quads'][key] if k==1 and ink=='414b55'])
    return xz(q[:,[[0,2,1],[0,3,2]],:].reshape(-1,3,3))

def compare(a,b):
    data=[]
    for file in sorted(a.glob('*_mesh.json')):
        path=b/file.name
        if not path.exists():continue
        tag=file.name.removesuffix('_mesh.json')
        new,old=(json.loads(f.read_bytes()) for f in [file,path])
        for root,row in [(a,new),(b,old)]:
            assert row['sha256']==hashlib.sha256((root/(tag+'_plan.json')).read_bytes()).hexdigest()
        branches=[r['id'] for r in new['roads'] if r['mouths']]
        assert len(branches)==2
        for x,y in zip(old['roads'],new['roads']):
            assert x['id']==y['id'] and x['points']==y['points'] and x['lanes']==y['lanes'],(tag,x['id'])
        after=report(tag,new,new,True)
        before=report(tag,old,new,False)
        areas=[overlap(*(surface(r,key) for key in branches))[0] for r in [old,new]]
        assert areas[0]>1.0 and areas[1]<.001,areas
        assert len(after)==len(before)==4
        row=dict(tag=tag,sha256=[old['sha256'],new['sha256']],before=before,after=after,branch_overlap_m2=areas)
        data.append(row)
        print(tag,'overlap_m2',*areas)
    assert data
    return data

if __name__=='__main__':
    cli=argparse.ArgumentParser()
    cli.add_argument('new',type=Path)
    cli.add_argument('old',type=Path)
    cli.add_argument('output',type=Path)
    args=cli.parse_args()
    rows=compare(args.new,args.old)
    args.output.write_text(json.dumps(rows,indent=2),encoding='utf8')
    print('matched pairs',len(rows))
    for k in ['paint','border','curb','rail']:
        before=[p[k]['end_distance'] for row in rows for p in row['before'] if p['field']=='open']
        after=[p[k]['edge_error'] for row in rows for p in row['after'] if p['field']=='open']
        nose=[p[k].get('joint_error',p[k]['min_end_vertex']) for row in rows for p in row['after'] if p['field']=='close']
        print(k,'outer before center distance m',min(before),max(before),'outer max error m',max(after),'nose joint error or nearest vertex m',min(nose),max(nose))
