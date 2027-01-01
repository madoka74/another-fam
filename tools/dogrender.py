"""앱이 실제로 그리는 방식으로 말티즈·코카 그려 보기 (0.14.96, shellrender 를 강아지 눈·코·크기에 맞춘 것, 도구 전용): 겹마다 무늬를 밉맵으로 줄여 읽고 오려 내기·투명 섞기를 앱(DogSkin.shellMat)과 같은 식으로.
고치기 전 몸(furVol 없음)도 앱과 같은 문턱으로 그림 — 형선님 12/31 화면의 가시 같은 털이 그대로 나옴. g++ 만 있으면 됨 (numba·scipy 안 씀).
쓰기:  import shellrender as SR; m = SR.Model('/저장소/길'); SR.view(m, 'sit', 0, 270, az=0, el=10, d=.62, head=True, light='room', lid=0, jaw=0).save('a.png')
       (자세 이름은 cat_anim.bin 의 동작, light = bright · room, ss=1 이면 기기처럼 거친 화소)"""
import os,sys,json,ctypes,math,subprocess
import numpy as np
from PIL import Image
import tempfile
RO=os.environ.get('AF_ROOT',os.path.join(os.path.dirname(os.path.abspath(__file__)),'..')); HERE=RO+'/tools'; sys.path.insert(0,HERE); LK=os.environ.get('LK','dog')
import famload; famload.setenv(LK)
SO=os.path.join(tempfile.mkdtemp(),'shellrender.so')
subprocess.run(['g++','-O3','-march=native','-ffast-math','-shared','-fPIC','-o',SO,os.path.join(HERE,'shellrender.cpp')],check=True)
lib=ctypes.CDLL(SO)
def _soft(names):
    # softrender 의 공·수염 그물 함수만 (numba 없이도 쓰게)
    import re; t=open(os.path.join(HERE,'softrender.py')).read(); ns={'np':np}
    for n in names: exec(re.search(r'^def %s\(.*?(?=^\S)'%n,t,re.M|re.S).group(0),ns)
    return [ns[n] for n in names]
_sphere,_,whisker_mesh=_soft(['_sphere','whisker_lines','whisker_mesh'])
lin=lambda c:np.where(np.asarray(c,float)<=.04045,np.asarray(c,float)/12.92,((np.asarray(c,float)+.055)/1.055)**2.4)
srgb=lambda c:np.where(c<=.0031308,c*12.92,1.055*np.clip(c,1e-9,None)**(1/2.4)-.055)
def mips(a):
    a=np.asarray(a,np.float32); 
    if a.ndim==2:a=a[...,None]
    o=[a.ravel()]
    while a.shape[0]>1:
        a=(a[::2,::2]+a[1::2,::2]+a[::2,1::2]+a[1::2,1::2])/4; o.append(a.ravel())
    return np.concatenate(o).astype(np.float32)
fp=ctypes.POINTER(ctypes.c_float); dp=ctypes.POINTER(ctypes.c_double); ip=ctypes.POINTER(ctypes.c_int64)
F=lambda a:None if a is None else np.ascontiguousarray(a,np.float32).ctypes.data_as(fp)
D=lambda a:a.ctypes.data_as(dp)
LIGHT={'bright':dict(amb=[.62,.64,.68],gnd=[.34,.33,.32],sun=[.55,.53,.50],bg=(.54,.56,.59),ex=1.),
       'room':dict(amb=[.30,.20,.10],gnd=[.10,.065,.03],sun=[.26,.17,.08],bg=(.42,.31,.13),ex=1.),
       'dark':dict(amb=[.42,.42,.43],gnd=[.015,.015,.015],sun=[.22,.22,.22],bg=(.10,.10,.10),ex=1.)}      # 어두운 방: 아래쪽이 거의 검어 굴곡 그늘이 짙게 드러남 (앱 화면 0.14.91)
famload.write_cache(LK)
import preview as PVW, dogrig as RG
if LK=='cocker':
    _gr=PVW.growth
    def _g2(a):
        r=_gr(a); return {'g':r['g']*1.55*float(np.interp(a,[180,270,365,450],[.82/.86,.93/.94,.98,1.])),'scale':r['scale']}      # 앱 cockerSize
    PVW.growth=_g2
import eyelids as EL
NSH=18
A=famload.anim(LK)
class Model:
    def __init__(s,root,spec=None):
        MD=root+'/ios/AnotherFam/Model/'; famload.MODEL=MD
        import toes; RG.EXTRA[:]=[]
        s.M=famload.model(LK); s.m=s.M['meta']; s.extra=list(RG.EXTRA); s.MD=MD
        s.fur=s.m.get('furVol'); s.m.setdefault('fur','fur')
        s.glass=0. if 'm.specular = .init(floatLiteral: 0)' in open(root+'/ios/AnotherFam/DogSkin.swift').read() else .35      # 앱 코드가 섞는 겹의 반사를 끄지 않으면 여기서도 번쩍이게
        img=lambda n,mo:np.asarray(Image.open(MD+n).convert(mo),float)/255
        s.C=mips(lin(img(s.m['fur']+'_c.png','RGB'))); s.cn=Image.open(MD+s.m['fur']+'_c.png').size[0]
        if s.fur:
            f=s.fur; a=img(f['tex']+'.png','L'); n=f['size']; s.vol=[mips(a[(i//f['cols'])*n:(i//f['cols']+1)*n,(i%f['cols'])*n:(i%f['cols']+1)*n]) for i in range(f['n'])]; s.vol.insert(0,None); s.vn=n
        else:
            h=np.round(img(s.m['fur']+'_h.png','L')*255); s.hn=h.shape[0]; s.vol=[]
            for k in range(NSH):
                t=k/17; key=int(round(min(.95,.08+.84*t*t)*100)); s.vol.append(mips((h>=int(key*2.55)).astype(np.float32)) if k else None)
    def tk(s,k): a,b=(s.fur or {}).get('t',[0,1]); return a+(b-a)*k/17
    def use(s):
        RG.EXTRA[:]=s.extra; PVW._META=s.m; M=s.M
        PVW.C=dict(V=M['V'],N=M['N'],UV=M['UV'],T=M['T'],BI=M['BI'],BW=M['BW'],FL=M['FL'],LG=M['LG'],CB=M['CB'],TZ=M['TZ'])
    def albedo(s,k,dark=0.):
        m=s.m; t=s.tk(k); nz=len(m['zones']); ZC=[[.94,.80,.58],[.90,.70,.44],[.82,.52,.25]]
        base=lambda z:np.array(ZC[min(2,z)])*(.82+.18*t) if LK=='cocker' else np.array([.80+.20*t,.75+.24*t,.70+.27*t])
        if m.get('zoneRGB'): rk=m.get('rootK',.85); base=lambda z:np.array(m['zoneRGB'][min(z,len(m['zoneRGB'])-1)])*(rk+(1-rk)*t)
        if s.fur:
            f=s.fur; r=np.array(f['root']); tp=np.array(f['tip'])
            def base(z):
                w=r+(tp-r)*t**f.get('rootP',1)
                if z in f.get('earZones',[]): w=w+(np.array(f['earPink'])-w)*f['earAmt'][f['earZones'].index(z)]*float(1-EL.ss(t,*f['earFade']))
                return w
        sh={e[0]:e for e in m.get('zoneShade',[])}; out=np.zeros((nz,3)); on=np.ones(nz)
        for z in range(nz):
            if z==m['mouthZone']: out[z]=[.80,.50,.52]; on[z]=1. if k==0 else 0.; continue
            if z in sh: e=sh[z]; b=base(e[1]); tc=np.array(m['lidRGB'] if len(e)>3 and e[3]==1 else m['lipRGB']); out[z]=b+(tc-b)*e[2]
            else: out[z]=base(z)
        return lin(out),on

def view(mod,clip='stand',i=0,age=1000,az=0,el=8,d=1.,at=None,w=500,h=500,fov=24,light='bright',lid=0.,jaw=0.,tongue=0.,ss=2,shells=18,roll=0.,mod_=None,cam_=None,head=False,crop=None,old=0,sway=None,skin=False,bgc=None,floor=True,alpha=False):
    mod.use(); m=mod.m; L_=LIGHT[light]; c=A[clip]; i=int(i)%c['n']; q=c['q'][i].copy(); p=c['p'][i]
    J=RG.IDX['jaw']
    if mod_: q=mod_(q)
    if jaw: q[J]=RG.qmul(q[J],RG.rx(jaw))
    PVW.LIDV=lid; os.environ['AF_TONGUE']=str(tongue)
    grav=np.array([0,-1.,0]); f=mod.fur or {}
    sh,n,(R,T,S),g=shells2(mod,q,p,age,sway)
    hd=RG.IDX['head']; sc=S[hd]; hp=lambda x:T[hd]+R[hd]@((np.array(x)-RG.REST[hd])*sc)
    W,H=w*ss,h*ss; a,e=math.radians(az),math.radians(el)
    ce=np.array(at,float) if at is not None else (hp(RG.REST[hd]+np.array([0,.005,.01]))if head else np.array([0,.14,0]))
    ce=ce*g; dd=d*g; cam=ce+dd*np.array([math.sin(a)*math.cos(e),math.sin(e),math.cos(a)*math.cos(e)])
    fw=(ce-cam)/dd; rt=np.cross(fw,[0,1,0]); rt/=np.linalg.norm(rt); up=np.cross(rt,fw); ff=.5*H/math.tan(math.radians(fov)/2); cr,sr=math.cos(math.radians(roll)),math.sin(math.radians(roll)); rt,up=rt*cr+up*sr,up*cr-rt*sr
    def proj(x):
        v=x-cam; z=v@fw; return np.ascontiguousarray(np.stack([W/2+ff*(v@rt)/np.maximum(z,1e-6),H/2-ff*(v@up)/np.maximum(z,1e-6),z],-1))
    global PJ,HP,ZB,G; G=g; PJ=lambda x:proj(np.atleast_2d(np.asarray(x,float))*g)[:,:2]/ss; HP=hp
    zb=np.full((H,W),1e9,np.float32); cb=np.zeros((H,W,3),np.float32); cb[:]=lin(bgc or L_['bg'])
    Ld=np.array([.45,.8,.55]); Ld/=np.linalg.norm(Ld); Vv=-fw
    def draw(P,N,T_,alb,uv=None,al=None,at_=None,an=0,ct=None,cn=0,mode=0,cull=0,spec=.0,shin=20.,wz=1,glass=0.):
        N=np.ascontiguousarray(N,float); T_=np.ascontiguousarray(T_,np.int64); alb=np.ascontiguousarray(alb,np.float32); uv=None if uv is None else np.ascontiguousarray(uv,float)
        al_=None if al is None else np.ascontiguousarray(al,np.float32)
        args=[np.ascontiguousarray(x,np.float32) for x in (Ld,L_['amb'],L_['sun'],L_['gnd'],Vv)]
        lib.layer(D(P),D(N),D(uv) if uv is not None else None,T_.ctypes.data_as(ip),len(T_),alb.ctypes.data_as(fp),al_.ctypes.data_as(fp) if al_ is not None else None,
            at_.ctypes.data_as(fp) if at_ is not None else None,an,ct.ctypes.data_as(fp) if ct is not None else None,cn,mode,cull,zb.ctypes.data_as(fp),cb.ctypes.data_as(fp),W,H,
            args[0].ctypes.data_as(fp),args[1].ctypes.data_as(fp),args[2].ctypes.data_as(fp),args[3].ctypes.data_as(fp),ctypes.c_float(spec),ctypes.c_float(shin),args[4].ctypes.data_as(fp),wz,ctypes.c_float(glass))
    if floor:
        gx=np.linspace(-1.5,1.5,61); X,Z=np.meshgrid(gx,gx,indexing='ij'); fl=np.stack([X.ravel(),0*X.ravel()-.0005,Z.ravel()],1); q0=(np.arange(60)[:,None]*61+np.arange(60)).ravel(); ft=np.concatenate([np.stack([q0,q0+61,q0+1],1),np.stack([q0+1,q0+61,q0+62],1)])
        draw(proj(fl),np.tile([0,1.,0],(len(fl),1)),ft,np.tile(lin([.60,.56,.50]),(len(ft),1)))
    M=mod.M; dark=float(np.interp(age,[0,90,365],[1,.5,0])); tz=M['TZ']
    M_=max(4,min(18,shells)); ks=sorted(set(int(math.floor(i*17/(M_-1)+.5)) for i in range(M_)))
    if skin: ks=[0]
    # 눈·코 등 (불투명 먼저 — 앱도 투명 겹은 나중)
    parts=[]
    ec=m.get('eyeRGB') or ([.10,.055,.03] if LK=='cocker' else [.035,.022,.016]); er=m['eyeR']*(.74 if LK=='cocker' else .86)
    for sgn in (1,-1):
        c0=np.array([sgn*m['eye'][0],m['eye'][1],m['eye'][2]]); p0,n0,t0=_sphere(c0,er,(1,1,1),n=90); co=ec
        if m.get('iris'):                                       # 0.14.97 앱 irisTexture·eyeGaze 와 같은 셈
            u=(p0[t0].mean(1)-c0)/er; u/=np.linalg.norm(u,axis=1,keepdims=True); f_=EL.gaze(m.get('eyeGaze',[0,0,0]),sgn)@np.array([0,0,1.]); d=u@f_; r=np.where(d>0,np.sqrt(np.clip(1-d*d,0,1)),1); by=round(float(np.interp(age,[0,90,365],[1,.5,0])),1)
            co=np.stack([np.interp(r,m['iris']['r'],[a[k]+(b[k]-a[k])*by for a,b in zip(m['iris']['c'],m['iris']['y'])]) for k in range(3)],1)
        parts.append((p0,n0,t0,co,.9,90.))
    ns=np.array(m['noseS']); N0=np.array(m['nose'])
    for c0,r0,co in [((0,0,0),(1,1,1),[.06,.055,.055])]+[((sx*.42,-.12,.78),(.24,.20,.26),[.004]*3) for sx in (1,-1)]+[((0,-.62,.62),(.06,.40,.12),[.004]*3)]:
        p0,n0,t0=_sphere(N0+ns*np.array(c0),1,ns*np.array(r0)); parts.append((p0,n0,t0,co,.10,14.))
    if m.get('noseMesh'):
        del parts[-4:]; q=m['noseMesh']; parts.append((np.array(q['p']).reshape(-1,3),np.array(q['n']).reshape(-1,3),np.array(q['t']).reshape(-1,3),[.06,.055,.055],.10,14.))
        for h_ in q['holes']: p0,n0,t0=_sphere(h_[:3],1,h_[3:]); parts.append((p0,n0,t0,[.004]*3,.02,14.))
    wh=None
    for P0,n0,t0,co,sp,shn in parts:
        P1=T[hd]+((P0-RG.REST[hd])*sc)@R[hd].T; n1=(n0/sc)@R[hd].T; co=np.asarray(co,float)
        draw(proj(P1*g),n1,t0,lin(co if co.ndim==2 else np.tile(co,(len(t0),1))),spec=sp,shin=shn)
    for c0,rr,M0,co in PVW.mouth_parts(m,R,T,S):
        p0,n0,t0=_sphere([0,0,0],1,rr); M0=np.array(M0); draw(proj((np.array(c0)+p0@M0.T)*g),n0@M0.T,t0,np.tile(lin(co),(len(t0),1)))
    tm=PVW.tongue_mesh(m,R,T,S); draw(proj(np.array(tm['P'])*g),np.array(tm['N']),np.array(tm['T']),np.tile(lin(tm['col']),(len(tm['T']),1)))
    for k in ks:
        alb,on=mod.albedo(k,dark); 
        if mod.fur:
            mode=0 if k==0 else (1 if k<f['blendFrom'] else 2); at_=mod.vol[k] if k else None
            on=on.copy()
            sp=f['spec']*mod.tk(k)**2
            draw(proj(sh[k]*g),n,M['T'],alb[tz],uv=M['UV'],al=on[tz],at_=at_,an=mod.vn,ct=mod.C if k else None,cn=mod.cn,mode=mode,cull=1,spec=sp,shin=8.,wz=mode!=2,glass=mod.glass if mode==2 else 0.)
        else:
            draw(proj(sh[k]*g),n,M['T'],alb[tz],uv=M['UV'],al=on[tz],at_=mod.vol[k],an=0 if not k else mod.hn,ct=mod.C if k else None,cn=mod.cn,mode=1 if k else 0,cull=1)
    ZB=(zb<1e8).reshape(h,ss,w,ss).mean((1,3))
    if alpha:                                                   # 바탕 투명: 검은 바탕·흰 바탕 두 번 그려 덮은 만큼을 냄
        return cb.copy()
    im=Image.fromarray((np.clip(srgb(np.clip(cb,0,1)),0,1)*255).astype(np.uint8))
    return im.resize((w,h),Image.LANCZOS) if ss>1 else im

def shells2(mod,q,p,age,sway=None):
    f=mod.fur
    if not f and sway is None: return PVW.shells(q,p,age,floor=0.)
    # 앱 compute 와 같은 셈 (털 길 휨 값만 몸 파일에서)
    sh,n,RT,g=PVW.shells(q,p,age,floor=None); C=PVW.C
    P=sh[0]; cb,cl=PVW.coat(age); LG=C['LG']; L=C['FL']*(cb+(cl-cb)*LG)/g
    d=(sh[17]-P)/np.maximum(L[:,None],1e-9)+(.20+.12*LG)[:,None]*np.array([0,1.,0])
    dr=f['droop'] if f else (.20,.12)
    dp=(dr[0]+dr[1]*LG)[:,None]*np.array([0,-1.,0])
    if f: q_=(dp*n).sum(1,keepdims=True); dp=dp-n*np.minimum(q_,0)*f['keep']
    if sway is not None: dp=dp+np.array(sway)*(.25+.75*LG)[:,None]
    out=[]
    for k in range(18):
        t=mod.tk(k); x=P+L[:,None]*(d*t+dp*t*t); x[:,1]=np.maximum(x[:,1],.0015*t); out.append(x)
    return np.array(out),n,RT,g
def sheet(ims,cols,labels=None):
    w,h=ims[0].size; r=(len(ims)+cols-1)//cols; o=Image.new('RGB',(w*cols,h*r),(255,255,255))
    for i,x in enumerate(ims): o.paste(x.resize((w,h)),((i%cols)*w,(i//cols)*h))
    return o


def cut(mod,*a,w=500,h=500,ss=2,**k):
    """바탕 투명한 그림 (보금자리 카드)"""
    A0=view(mod,*a,w=w,h=h,ss=ss,bgc=(0,0,0),floor=False,alpha=True,**k); A1=view(mod,*a,w=w,h=h,ss=ss,bgc=(1,1,1),floor=False,alpha=True,**k)
    al=np.clip(1-(A1-A0).mean(-1),0,1); rgb=np.where(al[...,None]>1e-3,A0/np.maximum(al[...,None],1e-3),0); o=np.concatenate([srgb(np.clip(rgb,0,1))*al[...,None],al[...,None]],-1)
    o=np.nan_to_num(o).reshape(h,ss,w,ss,4).mean((1,3)); o[...,:3]=np.where(o[...,3:]>1e-3,o[...,:3]/np.maximum(o[...,3:],1e-3),0); return Image.fromarray((np.clip(o,0,1)*255).astype(np.uint8),'RGBA')
